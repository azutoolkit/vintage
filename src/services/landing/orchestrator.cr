module Vintage
  module Landing
    # Moves queued reviews onto a repository's default branch.
    #
    # One `step` at a time per repository (a PostgreSQL advisory lock). A step takes the queued reviews that do
    # not touch the same files, squashes each onto the tip in memory, and pushes the result to
    # `vintage/landing/<n>` so CI runs on exactly the commit that would become the default branch. When the
    # checks pass, the default branch moves there by compare-and-swap; it never moves to a commit that was not
    # tested. A batch that fails is taken apart and each change tested alone. A change that no longer merges,
    # or fails alone, goes back to its author; an agent is handed the repair.
    class Orchestrator
      MAX_BATCH = 4
      # A step settles a batch and starts the next; this bounds how long one step keeps the lock.
      MAX_ROUNDS =                     6
      LOCK       = 7_141_000_000_000_i64

      def self.timeout : Time::Span
        (Azu::Env.fetch("LANDING_CHECK_TIMEOUT_MINUTES", "60").to_i? || 60).clamp(1, 1440).minutes
      end

      # Runs a step unless another process is in one for this repository. True when it ran.
      def self.run(repository_id : Int64) : Bool
        repository = Repository.find?(repository_id) || return false
        AdvisoryLocks.connection do |connection|
          key = LOCK + repository_id
          next false unless connection.query_one("SELECT pg_try_advisory_lock($1)", key, as: Bool)
          begin
            new(repository).step
            true
          ensure
            unlock(connection, key)
          end
        end
      end

      # Gives the lock back. A lock that cannot be given back stays with its pooled connection and keeps every
      # later step out, so that connection is closed instead: the server releases a session's locks with it.
      def self.unlock(connection : ::DB::Connection, key : Int64) : Nil
        connection.exec("SELECT pg_advisory_unlock($1)", key)
      rescue ex
        Log.warn { "lock #{key} could not be released (#{ex.message}); its connection is closed" }
        connection.close
      end

      # The repositories with something queued or under test, or with a batch nobody is in any more: the worker looks at them now and then, so a
      # check that never reports, or a trigger that was missed, does not leave a queue standing. Returns how many it stepped.
      def self.sweep : Int32
        ids = (LandingEntry.where(state: LandingEntry::LIVE).all.map(&.repository_id) +
               LandingBatch.where(state: LandingBatch::TESTING).all.map(&.repository_id)).uniq!
        ids.count do |id|
          run(id)
        rescue ex
          said = ex.is_a?(Git::Error) ? ex.logged : ex.message
          Log.warn { "landing: repository #{id} could not be stepped (#{said})" }
          false
        end
      end

      @organization : Organization
      @mirror : Git::Mirror

      def initialize(@repository : Repository, @host : Hosts::Host = Hosts.current)
        @organization = Organization.find!(@repository.organization_id)
        @mirror = Git::Mirror.for(@repository)
      end

      def step : Nil
        return unless @repository.landing_enabled && @repository.state == Repository::ACTIVE
        return hold if Hold.on?
        recover
        MAX_ROUNDS.times do
          break if Hold.on?
          batch = LandingBatch.where(repository_id: id, state: LandingBatch::TESTING).order(id: :asc).first
          break if batch.nil? && !LandingEntry.where(repository_id: id, state: LandingEntry::QUEUED).exists?
          @mirror.fetch(remote)
          main = @mirror.branch(@repository.default_branch)
          unless main
            Log.warn { "landing: #{@repository.full_name} has no branch #{@repository.default_branch}" }
            break
          end
          moved = batch ? settle(batch, main) : start(main)
          break unless moved
        end
      end

      # Looks at the batch under test. False while it is still waiting for its checks.
      # What is under test waits for its checks anew once landing goes on: they may not have run meanwhile.
      private def hold : Nil
        LandingBatch.where(repository_id: id, state: LandingBatch::TESTING).update_all(waits_from: Time.utc)
      end

      private def settle(batch : LandingBatch, main : String) : Bool
        members = LandingEntry.where(batch_id: batch.id.not_nil!).order(id: :asc).all
        entries = members.select { |entry| entry.state == LandingEntry::TESTING }
        if main != batch.base_sha
          # The push went through and the step stopped before writing it down: the batch is on the branch.
          return landed(batch, entries) if @mirror.merge_base(batch.tip_sha, main) == batch.tip_sha
          return stale(batch, entries, "#{@repository.default_branch} moved")
        end
        # The tip carries every member's commit: one taken out (cancelled) would land with the others.
        taken_out = entries.empty? || entries.size != members.size
        return stale(batch, entries, "a change in it was taken out or updated") if taken_out || entries.any? { |entry| ineligible(entry) }

        verdict = @repository.waits_for_checks? ? Checks.verdict(@repository, batch.tip_sha) : Checks::Verdict::Passed
        case verdict
        when .passed?
          land(batch, entries)
        when .failed?
          failed = Checks.of(@repository, batch.tip_sha).select { |check| check.state == Check::FAILED }
          said = failed.compact_map { |check| check.summary.presence.try { |summary| "#{check.name}: #{summary.rchop('.')}" } }
          fail(batch, entries, Failure.checks_failed(failed.map(&.name), said, batch.tip_sha))
        else
          started = batch.waits_from || batch.created_at || Time.utc
          return false if Time.utc - started < Orchestrator.timeout
          minutes = Orchestrator.timeout.total_minutes.to_i
          fail(batch, entries, verdict.none? ? Failure.no_checks(batch.tip_sha, minutes) : Failure.slow(batch.tip_sha, minutes))
        end
        true
      end

      # Moves the default branch to what was tested. A push that did not get through blames nobody: its error ends the step,
      # the batch stays as it is, and a later step pushes it again or sees that it had arrived.
      private def land(batch : LandingBatch, entries : Array(LandingEntry)) : Nil
        return if Hold.on?
        branch = @repository.default_branch
        if @mirror.push(remote, batch.tip_sha, branch, expect: batch.base_sha)
          landed(batch, entries)
        else
          stale(batch, entries, "#{branch} moved")
        end
      rescue ex : Git::Refused
        Log.warn { "landing: #{@repository.full_name} refused to move #{@repository.default_branch} to batch #{batch.id} (#{ex.logged})" }
        fail(batch, entries, Failure.push(@repository.default_branch, ex.reason), authors: false)
      end

      # The default branch has the batch's tip: what the batch carried has landed.
      private def landed(batch : LandingBatch, entries : Array(LandingEntry)) : Bool
        close(batch, LandingBatch::LANDED)
        @mirror.fetch(remote)
        entries.each { |entry| landed(entry, batch) }
        Background.check_conflicts(id)
        true
      end

      private def landed(entry : LandingEntry, batch : LandingBatch) : Nil
        sha = entry.merge_sha || batch.tip_sha
        entry.landed_sha = sha
        Queue.finish(entry, LandingEntry::LANDED)
        return unless review = Review.find?(entry.review_id)
        Review.where(id: review.id.not_nil!).update_all(status: Review::LANDED, updated_at: Time.utc)
        review.status = Review::LANDED
        Agents::Tasks.retire(review, entry.requested_by)
        @mirror.pin("landed-#{entry.id}", sha)
        Feed.add(@repository, "landed", "#{review.label} landed on #{@repository.default_branch} as #{short(sha)}.", review)
        Live.review(review, "landing")
        Notify.landed(review, entry, @repository, sha)
        Agents::Trust.reverted(@repository, review)
        # What was stacked on it can go now.
        Review.where(parent_review_id: review.id.not_nil!, status: Review::OPEN).all.each { |child| Queue.consider(child) }
      end

      # Entries still under test in a batch that is not: a step that stopped between closing a batch and
      # finishing its entries (the process died, the database went away) leaves them so, and nothing else
      # would look at them again. Those of a landed batch are on the default branch; the others are tested again.
      private def recover : Nil
        LandingEntry.where(repository_id: id, state: LandingEntry::TESTING).order(id: :asc).all.each do |entry|
          batch = entry.batch_id.try { |batch_id| LandingBatch.find?(batch_id) }
          next if batch && batch.state == LandingBatch::TESTING
          if batch && batch.state == LandingBatch::LANDED
            @mirror.fetch(remote)
            landed(entry, batch)
          else
            requeue(entry, solo: entry.solo)
          end
        end
      end

      # The batch did not pass. Several changes are tested again one by one; a single one goes back to its author.
      # `authors` is false when the failure says nothing about the changes themselves.
      private def fail(batch : LandingBatch, entries : Array(LandingEntry), reason : String, authors : Bool = true) : Nil
        close(batch, LandingBatch::FAILED, reason)
        if authors && entries.size > 1
          entries.each { |entry| requeue(entry, solo: true) }
          Feed.add(@repository, "failed", "#{labels(entries)} failed together. #{reason} Each is now tested alone.")
          return
        end
        entries.each do |entry|
          Queue.finish(entry, LandingEntry::FAILED, reason)
          next unless review = Review.find?(entry.review_id)
          Feed.add(@repository, "failed", "#{review.label} did not land. #{reason}", review)
          authors && repair(review, AgentTask::CHECKS, "#{review.label} was tested on top of #{@repository.default_branch} and did not pass. #{reason} " \
                                                       "Fix it on #{review.source_ref || "its branch"}, push, and submit the new commit as a revision of #{review.label} with this task in `answers`.")
          Live.review(review, "landing")
          Notify.did_not_land(review, entry, reason)
        end
      end

      private def stale(batch : LandingBatch, entries : Array(LandingEntry), why : String) : Bool
        close(batch, LandingBatch::STALE, why)
        entries.each { |entry| requeue(entry, solo: entry.solo) }
        Feed.add(@repository, "restarted", "#{labels(entries)} #{entries.size == 1 ? "is" : "are"} tested again: #{why}.") unless entries.empty?
        true
      end

      # Builds the next batch from the head of the line. False when nothing could be started.
      private def start(main : String) : Bool
        members = [] of {LandingEntry, Review}
        taken = Set(String).new
        tip = main
        LandingEntry.where(repository_id: id, state: LandingEntry::QUEUED).order(id: :asc).all.each do |entry|
          break if members.size >= MAX_BATCH
          review = Review.find?(entry.review_id)
          revision = Revision.find?(entry.revision_id)
          if why = ineligible(entry, review, revision)
            drop(entry, review, why)
            next
          end
          next unless review && revision && (head = revision.head_sha)

          paths = RevisionFile.where(revision_id: revision.id.not_nil!).all.flat_map { |file| [file.path, file.old_path].compact }
          next if !members.empty? && (entry.solo || paths.any? { |path| taken.includes?(path) })

          merge = @mirror.merge(tip, head)
          unless tree = merge.tree
            conflict(entry, review, merge.conflicts)
            next
          end
          if tree == @mirror.tree(tip)
            Queue.finish(entry, LandingEntry::FAILED, Failure.already_there(@repository.default_branch))
            Live.review(review, "landing")
            next
          end

          commit = @mirror.commit_tree(tree, [tip], message(review, revision), review.author_name, email(review))
          entry.merge_sha = commit
          members << {entry, review}
          taken.concat(paths)
          tip = commit
          break if entry.solo
        end
        return false if members.empty?

        batch = LandingBatch.new(@repository.organization_id, id, main, tip, "pending")
        batch.save!
        batch.ref = "vintage/landing/#{batch.id}"
        batch.save!
        @mirror.pin("landing-#{batch.id}", tip)
        # A second try can produce the very same commit; what CI said about the first try is not its answer.
        Checks.forget(@repository, tip)
        return true if @repository.waits_for_checks? && !publish(batch, members.map(&.[0]))
        members.each do |entry, review|
          entry.state = LandingEntry::TESTING
          entry.batch_id = batch.id
          entry.save!
          Live.review(review, "landing")
        end
        together = members.size > 1 ? " together" : ""
        waits = @repository.waits_for_checks? ? "Testing #{labels(members.map(&.[0]))}#{together} as #{short(tip)}." : "Landing #{labels(members.map(&.[0]))} without waiting for checks."
        Feed.add(@repository, "testing", waits)
        @host.speculated(@repository, @mirror, tip) if @repository.waits_for_checks?
        true
      end

      # Hands the batch's commit to CI. False when the Git host will not have it: the change it refuses leaves the
      # queue with the reason, and one of several is found by testing each alone, as after a failed check. Any
      # other error (the network, a host in trouble) blames nobody: the batch is closed, its changes keep their
      # places, and the error ends the step so that a later one tries again.
      private def publish(batch : LandingBatch, entries : Array(LandingEntry)) : Bool
        @mirror.publish(remote, batch.tip_sha, batch.ref)
        true
      rescue ex : Git::Refused
        Log.warn { "landing: #{@repository.full_name} refused batch #{batch.id} (#{ex.logged})" }
        # Nobody is asked to repair a change alone: what is missing is a permission or a rule, as in `land`.
        fail(batch, entries, Failure.refused(ex.reason), authors: entries.size > 1)
        false
      rescue ex : Git::Error | GitHub::Error | IO::Error
        close(batch, LandingBatch::STALE, "The commit to test could not be pushed.")
        raise ex
      end

      private def conflict(entry : LandingEntry, review : Review, paths : Array(String)) : Nil
        shown = Failure.shown(paths)
        reason = Failure.conflict(@repository.default_branch, paths)
        Queue.finish(entry, LandingEntry::CONFLICT, reason)
        Feed.add(@repository, "conflict", "#{review.label} did not land. #{reason}", review)
        repair(review, AgentTask::CONFLICT, "#{review.label} no longer merges into #{@repository.default_branch}: #{shown}. " \
                                            "Read both sides and where they came from with vintage_get_conflicts. " \
                                            "Bring #{review.source_ref || "its branch"} up to date with #{@repository.default_branch}, resolve the conflicts, push, " \
                                            "and submit the new commit as a revision of #{review.label} with this task in `answers`.")
        Live.review(review, "landing")
        Notify.did_not_land(review, entry, reason)
      end

      private def repair(review : Review, kind : String, instruction : String) : Bool
        return false unless Agents::Tasks.repair(review, kind, instruction)
        Feed.add(@repository, "repair", "#{review.author_name} was asked to repair #{review.label}.", review)
        true
      end

      private def drop(entry : LandingEntry, review : Review?, why : String) : Nil
        Queue.finish(entry, LandingEntry::CANCELLED, why)
        return unless review
        Feed.add(@repository, "cancelled", "#{review.label} left the queue. #{why}", review)
        Live.review(review, "landing")
      end

      private def requeue(entry : LandingEntry, solo : Bool) : Nil
        entry.state = LandingEntry::QUEUED
        entry.batch_id = nil
        entry.merge_sha = nil
        entry.solo = solo
        entry.save!
        Review.find?(entry.review_id).try { |review| Live.review(review, "landing") }
      end

      private def close(batch : LandingBatch, state : String, failure : String? = nil) : Nil
        batch.state = state
        batch.failure = failure
        batch.finished_at = Time.utc
        batch.save!
        @mirror.unpublish(remote, batch.ref) if @repository.waits_for_checks?
      end

      # Why an entry may not land any more; nil while it may.
      private def ineligible(entry : LandingEntry) : String?
        ineligible(entry, Review.find?(entry.review_id), Revision.find?(entry.revision_id))
      end

      private def ineligible(entry : LandingEntry, review : Review?, revision : Revision?) : String?
        return "Its review is gone." unless review && revision
        return "A newer revision arrived; it needs its own approvals." unless Queue.target(review).try(&.id) == revision.id
        Queue.refusal(@organization, review, @repository)
      end

      private def message(review : Review, revision : Revision) : String
        approvers = Approval.where(revision_id: revision.id.not_nil!).order(created_at: :asc).all.map { |approval| "@#{approval.login}" }
        String.build do |text|
          text << review.title << " (" << review.label << ")\n"
          text << "\n" << review.intent.strip << "\n" unless review.intent.strip.empty?
          text << "\nReview: " << Address.base << "/" << @organization.slug << "/reviews/" << review.number << "\n"
          text << "Approved-by: " << approvers.join(", ") << "\n" unless approvers.empty?
        end
      end

      private def email(review : Review) : String
        review.by_agent? ? "#{review.author_name}@agents.vintage.invalid" : "#{review.author_name}@users.noreply.github.com"
      end

      private def labels(entries : Array(LandingEntry)) : String
        names = entries.compact_map { |entry| Review.find?(entry.review_id).try(&.label) }
        names.size <= 1 ? names.join : "#{names[0..-2].join(", ")} and #{names.last}"
      end

      private def short(sha : String) : String
        sha[0, 7]
      end

      private def id : Int64
        @repository.id.not_nil!
      end

      private def remote : Git::Remote
        @host.remote(@organization, @repository)
      end
    end
  end
end
