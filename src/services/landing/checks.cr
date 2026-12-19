module Vintage
  module Landing
    # What CI says about a commit. GitHub reports check runs and commit statuses by webhook; each lands here
    # under its name. A repository may name the checks that must pass; otherwise every check that reports counts.
    module Checks
      enum Verdict
        # Nothing has reported yet.
        None
        Pending
        Passed
        Failed
      end

      SUMMARY_MAX = 300

      def self.record(repository : Repository, sha : String, name : String, state : String, summary : String? = nil) : Nil
        return unless sha.matches?(Git::SHA) && !name.strip.empty? && state.in?(Check::PENDING, Check::PASSED, Check::FAILED)
        VintageDB.exec_query do |connection|
          connection.exec(<<-SQL, repository.id.not_nil!, sha, name.strip[0, 200], state, summary.try(&.strip[0, SUMMARY_MAX]))
            INSERT INTO checks (repository_id, sha, name, state, summary, created_at, updated_at)
            VALUES ($1, $2, $3, $4, $5, now(), now())
            ON CONFLICT (repository_id, sha, name) DO UPDATE SET state = $4, summary = $5, updated_at = now()
            SQL
        end
      end

      def self.of(repository : Repository, sha : String) : Array(Check)
        Check.where(repository_id: repository.id.not_nil!, sha: sha).order(name: :asc).all
      end

      def self.verdict(repository : Repository, sha : String) : Verdict
        verdict(repository.required_check_names, of(repository, sha))
      end

      def self.verdict(required : Array(String), checks : Array(Check)) : Verdict
        return Verdict::None if checks.empty?
        counted = required.empty? ? checks : checks.select { |check| required.includes?(check.name) }
        return Verdict::Failed if counted.any? { |check| check.state == Check::FAILED }
        return Verdict::Pending if counted.any? { |check| check.state == Check::PENDING }
        return Verdict::Pending unless required.all? { |name| counted.any? { |check| check.name == name } }
        counted.empty? ? Verdict::Pending : Verdict::Passed
      end

      # The verdict for each of `shas`, with one query.
      def self.verdicts(repository : Repository, shas : Array(String)) : Hash(String, Verdict)
        return {} of String => Verdict if shas.empty?
        required = repository.required_check_names
        found = Check.where(repository_id: repository.id.not_nil!, sha: shas).all.group_by(&.sha)
        shas.to_h { |sha| {sha, verdict(required, found[sha]? || [] of Check)} }
      end

      def self.forget(repository : Repository, sha : String) : Nil
        Check.where(repository_id: repository.id.not_nil!, sha: sha).delete_all
      end

      # The names of the checks that failed on `sha`, for a sentence.
      def self.failed(repository : Repository, sha : String) : Array(String)
        of(repository, sha).select { |check| check.state == Check::FAILED }.map(&.name)
      end
    end

    # A repository's landing feed.
    module Feed
      def self.add(repository : Repository, kind : String, line : String, review : Review? = nil) : Nil
        event = LandingEvent.new(repository.organization_id, repository.id.not_nil!, kind, line[0, 500])
        event.review_id = review.try(&.id)
        event.save!
        Live.landing(repository)
      end

      def self.recent(repository : Repository, count : Int32 = 30) : Array(LandingEvent)
        LandingEvent.where(repository_id: repository.id.not_nil!).order(id: :desc).limit(count).all
      end
    end
  end
end
