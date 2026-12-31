module Vintage
  module Landing
    # What the landing pages show: the health of a default branch, who is in line, what is under test,
    # what stopped, and what happened lately.
    module Board
      record Summary, repository : Repository, health : Checks::Verdict, tip : String?, queued : Int32,
        testing : Int32, stopped : Int32

      record Commit, sha : String, subject : String, author : String, at : Time, verdict : Checks::Verdict,
        review : Review?

      record Waiting, entry : LandingEntry, review : Review, place : Int32

      record Stopped, entry : LandingEntry, review : Review, repair : AgentTask? do
        def already_there? : Bool
          Failure.already_there?(entry)
        end
      end

      record Testing, batch : LandingBatch, members : Array(Waiting), checks : Array(Check)

      # One line per repository, for the page that shows them all.
      def self.summaries(repositories : Array(Repository)) : Array(Summary)
        ids = repositories.map(&.id.not_nil!)
        entries = ids.empty? ? [] of LandingEntry : LandingEntry.where(repository_id: ids, state: LandingEntry::LIVE).all
        halted = stopped_entries(ids).reject { |entry| Failure.already_there?(entry) }.group_by(&.repository_id)
        live = entries.group_by(&.repository_id)
        repositories.map do |repository|
          id = repository.id.not_nil!
          own = live[id]? || [] of LandingEntry
          tip = repository.landing_enabled ? tip(repository) : nil
          health = tip ? Checks.verdict(repository, tip) : Checks::Verdict::None
          Summary.new(repository, health, tip, own.count { |entry| entry.state == LandingEntry::QUEUED },
            own.count { |entry| entry.state == LandingEntry::TESTING }, (halted[id]? || [] of LandingEntry).size)
        end
      end

      def self.tip(repository : Repository) : String?
        mirror = Git::Mirror.for(repository)
        mirror.exists? ? mirror.branch(repository.default_branch) : nil
      rescue Git::Error
        nil
      end

      # The newest commits of the default branch with what CI said about each.
      def self.commits(repository : Repository, count : Int32 = 10) : Array(Commit)
        tip = tip(repository) || return [] of Commit
        log = Git::Mirror.for(repository).log(tip, count)
        shas = log.map(&.sha)
        verdicts = Checks.verdicts(repository, shas)
        landed = LandingEntry.where(repository_id: repository.id.not_nil!, landed_sha: shas).all
        reviews = landed.empty? ? {} of Int64 => Review : Review.where(id: landed.map(&.review_id)).all.index_by(&.id.not_nil!)
        by_sha = landed.to_h { |entry| {entry.landed_sha.not_nil!, reviews[entry.review_id]?} }
        log.map { |commit| Commit.new(commit.sha, commit.subject, commit.author, commit.at, verdicts[commit.sha], by_sha[commit.sha]?) }
      rescue Git::Error
        [] of Commit
      end

      def self.testing(repository : Repository) : Testing?
        batch = LandingBatch.where(repository_id: repository.id.not_nil!, state: LandingBatch::TESTING).order(id: :asc).first || return
        entries = LandingEntry.where(batch_id: batch.id.not_nil!, state: LandingEntry::TESTING).order(id: :asc).all
        Testing.new(batch, waiting(entries), Checks.of(repository, batch.tip_sha))
      end

      def self.queued(repository : Repository) : Array(Waiting)
        waiting(LandingEntry.where(repository_id: repository.id.not_nil!, state: LandingEntry::QUEUED).order(id: :asc).all)
      end

      # Open reviews whose last try did not land: someone has to do something.
      def self.stopped(repositories : Array(Repository)) : Array(Stopped)
        entries = stopped_entries(repositories.map(&.id.not_nil!))
        return [] of Stopped if entries.empty?
        reviews = Review.where(id: entries.map(&.review_id)).all.index_by(&.id.not_nil!)
        tasks = AgentTask.where(review_id: entries.map(&.review_id), kind: AgentTask::LANDING_REPAIRS).order(id: :asc).all.group_by(&.review_id)
        entries.compact_map do |entry|
          reviews[entry.review_id]?.try { |review| Stopped.new(entry, review, tasks[entry.review_id]?.try(&.last?)) }
        end
      end

      # The latest entry of each open review, when it failed or conflicted and nothing newer is in line.
      private def self.stopped_entries(repository_ids : Array(Int64)) : Array(LandingEntry)
        return [] of LandingEntry if repository_ids.empty?
        recent = LandingEntry.where(repository_id: repository_ids).order(id: :desc).limit(400).all
        latest = recent.group_by(&.review_id).values.map(&.first)
        halted = latest.select { |entry| entry.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT) }
        return halted if halted.empty?
        open = Review.where(id: halted.map(&.review_id), status: Review::OPEN).all.map(&.id.not_nil!).to_set
        halted.select { |entry| open.includes?(entry.review_id) }
      end

      private def self.waiting(entries : Array(LandingEntry)) : Array(Waiting)
        return [] of Waiting if entries.empty?
        reviews = Review.where(id: entries.map(&.review_id)).all.index_by(&.id.not_nil!)
        entries.each_with_index.compact_map do |entry, index|
          reviews[entry.review_id]?.try { |review| Waiting.new(entry, review, index + 1) }
        end.to_a
      end
    end
  end
end
