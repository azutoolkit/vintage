module Vintage
  module Landing
    # Finds the commit a default branch started failing with, when CI did not say.
    #
    # `Health` narrows a failure to the commits since the last one that passed. With several, CI ran on the
    # newest ones only (a direct push of many, or a batch that landed several changes). Bisect asks CI about
    # the middle one, keeps the half the failure is in, and goes on until one commit is left. That commit is
    # pushed unchanged to `vintage/landing/bisect-<id>-<commit>`, a name under the pattern CI already runs on
    # for landing. The culprit's revert is then opened as a review, which lands by the policy like any other.
    #
    # A search ends by itself: when the branch passes again, when CI does not answer within the landing
    # timeout, or when its commits can no longer be read. One runs per repository, and one per failing commit.
    class Bisect
      PREFIX = "vintage/landing/bisect-"

      # The index in `range` (oldest first, the last known to fail) of the commit to ask CI about next.
      def self.middle(range : Array(String)) : Int32
        (range.size - 1) // 2
      end

      # What is left of `range` once CI has spoken about the commit at `index`.
      def self.narrow(range : Array(String), index : Int32, failed : Bool) : Array(String)
        failed ? range[..index] : range[(index + 1)..]
      end

      def self.branch(bisection : Bisection, sha : String) : String
        "#{PREFIX}#{bisection.id}-#{sha[0, 12]}"
      end

      def self.running(repository : Repository) : Bisection?
        Bisection.find_by(repository_id: repository.id.not_nil!, state: Bisection::RUNNING)
      end

      # The newest search of a repository, for its landing page.
      def self.latest(repository : Repository) : Bisection?
        Bisection.where(repository_id: repository.id.not_nil!).order(id: :desc).first?
      end

      # The commit a running search waits on, for the poller to ask GitHub about.
      def self.watched(repository : Repository) : Array(String)
        [running(repository).try(&.testing_sha)].compact
      end

      # Called when a check failed on the default branch's newest commit: starts a search when CI left more
      # than one commit to blame, and opens the revert at once when it left exactly one.
      def self.consider(repository : Repository, host : Hosts::Host = Hosts.current) : Bisection?
        return unless repository.landing_enabled && repository.bisect_enabled && repository.waits_for_checks? && !repository.archived
        return if running(repository)
        health = Health.of(Board.commits(repository, Revert::WINDOW))
        return unless health.failing? && !health.suspects.empty?
        range = health.suspects.reverse.map(&.sha)
        id = VintageDB.insert.into(:bisections).values(
          repository_id: repository.id.not_nil!, bad_sha: range.last, suspects: range.to_json, candidates: range.size,
          steps: 0, state: Bisection::RUNNING, created_at: Time.utc, updated_at: Time.utc,
        ).on_conflict(:repository_id, :bad_sha).do_nothing.back(:id).get(Int64)
        return unless id
        bisection = Bisection.find?(id) || return
        if range.size > 1
          Feed.add(repository, "bisect", "Bisect started: #{repository.default_branch} fails, and CI did not run on #{range.size - 1} of the #{range.size} commits since it last passed.")
        end
        new(repository, host).advance(bisection)
        bisection
      end

      # Moves a repository's running search on, when there is one.
      def self.step(repository : Repository, host : Hosts::Host = Hosts.current, now : Time = Time.utc) : Nil
        running(repository).try { |bisection| new(repository, host).advance(bisection, now) }
      end

      def initialize(@repository : Repository, @host : Hosts::Host = Hosts.current)
        @mirror = Git::Mirror.for(@repository)
      end

      def advance(bisection : Bisection, now : Time = Time.utc) : Nil
        return unless bisection.running?
        return finish(bisection, Bisection::CANCELLED, "Bisect is turned off for #{@repository.full_name}.") unless @repository.landing_enabled && @repository.bisect_enabled
        branch = @repository.default_branch
        commits = Board.commits(@repository, Revert::WINDOW)
        return finish(bisection, Bisection::CANCELLED, "#{branch} passes again.") if commits.first?.try(&.verdict.passed?)
        unless commits.any? { |commit| commit.sha == bisection.bad_sha }
          return finish(bisection, Bisection::GAVE_UP, "#{bisection.bad_sha[0, 7]} is no longer among the newest #{Revert::WINDOW} commits of #{branch}.")
        end

        range = bisection.range
        while range.size > 1
          index = Bisect.middle(range)
          sha = range[index]
          verdict = Checks.verdict(@repository, sha)
          if verdict.passed? || verdict.failed?
            unpublish(bisection, sha) if bisection.testing_sha == sha
            range = Bisect.narrow(range, index, verdict.failed?)
            keep(bisection, range, nil)
          elsif bisection.testing_sha == sha
            return unless now - (bisection.updated_at || now) >= Orchestrator.timeout
            unpublish(bisection, sha)
            minutes = Orchestrator.timeout.total_minutes.to_i
            return finish(bisection, Bisection::GAVE_UP, verdict.none? ? Failure.no_checks(sha, minutes) : Failure.slow(sha, minutes))
          else
            publish(bisection, sha, range)
          end
        end
        range.first?.try { |culprit| found(bisection, culprit) }
      rescue ex : Git::Error | GitHub::Error
        Log.warn { "Bisect #{bisection.id} of #{@repository.full_name} stopped: #{ex.message}" }
        finish(bisection, Bisection::GAVE_UP, "The commits could not be pushed for CI to test: #{ex.message.to_s[0, 200]}")
      end

      private def publish(bisection : Bisection, sha : String, range : Array(String)) : Nil
        organization = Organization.find!(@repository.organization_id)
        @mirror.publish(@host.remote(organization, @repository), sha, Bisect.branch(bisection, sha))
        bisection.steps += 1
        keep(bisection, range, sha)
        Live.landing(@repository)
        @host.speculated(@repository, @mirror, sha)
      end

      private def unpublish(bisection : Bisection, sha : String) : Nil
        organization = Organization.find?(@repository.organization_id) || return
        @mirror.unpublish(@host.remote(organization, @repository), Bisect.branch(bisection, sha))
      rescue ex : Git::Error | GitHub::Error
        Log.warn { "Bisect #{bisection.id}: the branch of #{sha[0, 7]} stays: #{ex.message}" }
      end

      private def keep(bisection : Bisection, range : Array(String), testing : String?) : Nil
        bisection.suspects = range.to_json
        bisection.testing_sha = testing
        bisection.updated_at = Time.utc
        Bisection.where(id: bisection.id.not_nil!, state: Bisection::RUNNING)
          .update_all(suspects: bisection.suspects, testing_sha: testing, steps: bisection.steps, updated_at: bisection.updated_at)
      end

      private def finish(bisection : Bisection, state : String, reason : String) : Nil
        bisection.testing_sha.try { |sha| unpublish(bisection, sha) }
        changed = Bisection.where(id: bisection.id.not_nil!, state: Bisection::RUNNING)
          .update_all(state: state, reason: reason, testing_sha: nil, finished_at: Time.utc, updated_at: Time.utc)
        return if changed.zero?
        bisection.state = state
        bisection.reason = reason
        Feed.add(@repository, "bisect", "Bisect stopped: #{reason}") if state == Bisection::GAVE_UP && bisection.candidates > 1
        Live.landing(@repository)
      end

      # One commit is left. Its revert is opened as a review; when that cannot be built, the page says why.
      private def found(bisection : Bisection, culprit : String) : Nil
        changed = Bisection.where(id: bisection.id.not_nil!, state: Bisection::RUNNING)
          .update_all(state: Bisection::FOUND, culprit_sha: culprit, testing_sha: nil, finished_at: Time.utc, updated_at: Time.utc)
        return if changed.zero?
        bisection.state = Bisection::FOUND
        bisection.culprit_sha = culprit
        branch = @repository.default_branch
        searched = bisection.candidates > 1
        if searched
          Feed.add(@repository, "bisect", "Bisect found that #{branch} started failing with #{culprit[0, 7]}, after asking CI about #{bisection.steps} #{bisection.steps == 1 ? "commit" : "commits"}.")
          # The newest failing commit was struck when it failed; a commit CI never ran on was not.
          Agents::Trust.red(@repository, culprit) unless culprit == bisection.bad_sha
        end
        review = revert(bisection, culprit)
        line = "#{branch} started failing with #{culprit[0, 7]}." + (review ? " #{review.label} takes it back out." : "")
        Notify.culprit(@repository, culprit, line, review)
        Live.landing(@repository)
      end

      private def revert(bisection : Bisection, culprit : String) : Review?
        organization = Organization.find?(@repository.organization_id) || return
        review = Revert.new(organization, @repository, @host).open_found(culprit, searched: bisection.candidates > 1)
        Bisection.where(id: bisection.id.not_nil!).update_all(revert_review_id: review.id.not_nil!, updated_at: Time.utc)
        bisection.revert_review_id = review.id
        review
      rescue ex : Revert::Refused | Git::Error | GitHub::Error
        reason = "Its revert was not opened: #{ex.message.to_s[0, 300]}"
        Bisection.where(id: bisection.id.not_nil!).update_all(reason: reason, updated_at: Time.utc)
        bisection.reason = reason
        Feed.add(@repository, "bisect", "The revert of #{culprit[0, 7]} was not opened: #{ex.message.to_s[0, 300]}")
        nil
      end
    end
  end
end
