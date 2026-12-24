module Vintage
  module Insights
    # How continuous integration does: how often it passes, how long an answer takes, how long a default branch stays
    # broken, and which checks cannot be trusted. `load` reads `check_runs`; `Builder` only computes.
    module CI
      LIMIT = 100_000
      # Checks of one commit that start this long after the others finished were not started by its push.
      PAUSE = 10.minutes
      # A check that failed and was not run again for this long was renamed or removed: nothing waits for it.
      FORGOTTEN = 7.days
      # How many checks "Where to look first" lists.
      WORST = 5
      # What a commit is pushed as only to ask CI a question whose answer may well be "it fails".
      QUESTIONS = ["vintage/landing/proof-", Landing::Bisect::PREFIX]

      enum Outcome
        Passed
        Failed
        # Not needed for this commit.
        Skipped
        # No answer: cancelled, mostly by a newer push.
        Unfinished

        def self.of(conclusion : String) : Outcome
          case conclusion
          when "success"                                 then Passed
          when "failure", "timed_out", "startup_failure" then Failed
          when "skipped", "neutral"                      then Skipped
          else                                                Unfinished
          end
        end
      end

      # One attempt of one check. `suite` keeps apart two workflows that name a check the same.
      record Attempt, id : Int64, repository_id : Int64, suite : Int64, sha : String, branch : String, name : String,
        outcome : Outcome, started : Time, finished : Time do
        def key : {Int64, String}
          {suite, name}
        end
      end

      # What CI did for one push: each check's attempts, the first one first.
      class Round
        getter repository_id : Int64
        getter checks : Array(Array(Attempt))

        def initialize(@checks : Array(Array(Attempt)))
          @repository_id = @checks.first.first.repository_id
        end

        # Each check's first attempt that gave an answer.
        getter firsts : Array(Attempt) do
          checks.map { |attempts| attempts.find(attempts.first) { |attempt| !attempt.outcome.unfinished? } }
        end

        # Whether the commit passed the first time; nil when CI did not get to say.
        def passed? : Bool?
          return false if firsts.any?(&.outcome.failed?)
          return nil if firsts.any?(&.outcome.unfinished?)
          firsts.any?(&.outcome.passed?) ? true : nil
        end

        def flaky? : Bool
          checks.any? { |attempts| CI.flaky?(attempts) }
        end

        def started : Time
          answered.min_of(&.started)
        end

        def time : Time::Span
          answered.max_of(&.finished) - started
        end

        private def answered : Array(Attempt)
          firsts.select { |attempt| attempt.outcome.passed? || attempt.outcome.failed? }
        end
      end

      # Failed, then passed, on the same commit.
      def self.flaky?(attempts : Array(Attempt)) : Bool
        failed = attempts.index(&.outcome.failed?)
        !failed.nil? && attempts[failed..].any?(&.outcome.passed?)
      end

      def self.share(part : Int32, whole : Int32) : Int32?
        whole.zero? ? nil : (part * 100.0 / whole).round.to_i
      end

      # The key figures of one period.
      record Figures, rounds : Int32, passed : Int32, flaky : Int32, times : Times, recovery : Times do
        def passed_share : Int32?
          CI.share(passed, rounds)
        end

        def flaky_share : Int32?
          CI.share(flaky, rounds)
        end
      end

      # A column of the charts: a day, or a week ending on `last`.
      record Bucket, first : Time, last : Time, passed : Int32, failed : Int32, times : Times

      record Suspect, repository : Repository, name : String, runs : Int32, failed : Int32, flaky : Int32, times : Times do
        def failed_share : Int32
          CI.share(failed, runs) || 0
        end
      end

      # A default branch that fails now.
      record Broken, repository : Repository, since : Time::Span

      record Summary, now : Figures, before : Figures, buckets : Array(Bucket), suspects : Array(Suspect),
        broken : Array(Broken), capped : Bool

      # Whole days (UTC), today included, so that a column is a day; `before` is as many days before them.
      record Period, days : Int32, now : Time do
        def from : Time
          now.to_utc.at_beginning_of_day - (days - 1).days
        end

        def before : Time
          from - days.days
        end
      end

      def self.load(repositories : Array(Repository), window : Window) : Array(Attempt)
        ids = repositories.map(&.id.not_nil!)
        return [] of Attempt if ids.empty?
        from = Period.new(window.days, window.to).before
        CheckRun.where(repository_id: ids).where { started_at >= from }.order(started_at: :desc).limit(LIMIT).all.map do |run|
          Attempt.new(run.id.not_nil!, run.repository_id, run.suite_id || 0_i64, run.sha, run.branch, run.name,
            Outcome.of(run.conclusion), run.started_at, run.finished_at)
        end
      end

      class Builder
        @repositories : Hash(Int64, Repository)
        @attempts : Array(Attempt)
        @period : Period
        @capped : Bool

        def initialize(repositories : Array(Repository), attempts : Array(Attempt), window : Window)
          @repositories = repositories.index_by(&.id.not_nil!)
          @period = Period.new(window.days, window.to)
          @capped = attempts.size >= LIMIT
          required = @repositories.transform_values(&.required_check_names)
          @attempts = attempts.select do |attempt|
            next false if QUESTIONS.any? { |prefix| attempt.branch.starts_with?(prefix) }
            names = required[attempt.repository_id]? || next false
            names.empty? || names.includes?(attempt.name)
          end.sort_by! { |attempt| {attempt.started, attempt.id} }
        end

        def summary : Summary
          rounds = pushes.reject(&.passed?.nil?)
          now, before = rounds.partition { |round| round.started >= @period.from }
          before.select! { |round| round.started >= @period.before }
          repairs, broken = recoveries
          healed = ->(from : Time, to : Time) { repairs.select { |at, _| at >= from && at < to }.map(&.last) }
          Summary.new(
            figures(now, healed.call(@period.from, @period.now + 1.second)),
            figures(before, healed.call(@period.before, @period.from)),
            buckets(now), suspects(now), broken, @capped)
        end

        # What each push started: the checks of a commit on a branch, up to the first pause. What runs on the commit
        # after that was started by a schedule or by hand (a backup, a nightly run), and says nothing about the push.
        private getter pushes : Array(Round) do
          @attempts.group_by { |attempt| {attempt.repository_id, attempt.sha, attempt.branch} }.values.map do |attempts|
            checks = attempts.group_by(&.key).values # ordered by their first attempts
            quiet = checks.first.first.finished + PAUSE
            Round.new(checks.take_while do |runs|
              (runs.first.started <= quiet).tap { quiet = {quiet, runs.first.finished + PAUSE}.max }
            end)
          end
        end

        private def figures(rounds : Array(Round), healed : Array(Time::Span)) : Figures
          Figures.new(rounds.size, rounds.count(&.passed?), rounds.count(&.flaky?), Times.of(rounds.map(&.time)), Times.of(healed))
        end

        # Days for a week or a month, weeks for a quarter; the last column ends today.
        private def buckets(rounds : Array(Round)) : Array(Bucket)
          step = @period.days > 31 ? 7 : 1
          today = @period.now.to_utc.at_beginning_of_day
          count = (@period.days / step).ceil.to_i
          found = rounds.group_by { |round| (today - round.started.to_utc.at_beginning_of_day).days // step }
          (0...count).map do |back|
            last = today - (back * step).days
            members = found[back]? || [] of Round
            passed = members.count(&.passed?)
            Bucket.new({last - (step - 1).days, @period.from}.max, last, passed, members.size - passed, Times.of(members.map(&.time)))
          end.reverse!
        end

        # The checks that failed most, then those that failed and passed on one commit.
        private def suspects(rounds : Array(Round)) : Array(Suspect)
          checks = rounds.flat_map(&.checks).group_by { |attempts| {attempts.first.repository_id, attempts.first.name} }
          list = checks.compact_map do |(id, name), runs|
            answers = runs.compact_map { |attempts| attempts.find { |each| each.outcome.passed? || each.outcome.failed? } }
            failed = answers.count(&.outcome.failed?)
            next if failed.zero?
            Suspect.new(@repositories[id], name, answers.size, failed, runs.count { |attempts| CI.flaky?(attempts) },
              Times.of(answers.map { |attempt| attempt.finished - attempt.started }))
          end
          list.sort_by { |each| {-each.failed, -each.failed_share, each.repository.name, each.name} }.first(WORST)
        end

        # How long each default branch failed: from the first check that failed until none of them was failing.
        # Gives the repairs, with when they came, and the branches still failing.
        private def recoveries : {Array({Time, Time::Span}), Array(Broken)}
          repairs = [] of {Time, Time::Span}
          broken = [] of Broken
          known = pushes.flat_map(&.checks).map { |attempts| {attempts.first.repository_id, attempts.first.name} }.to_set
          @attempts.group_by(&.repository_id).each do |id, attempts|
            repository = @repositories[id]
            red = Red.new
            # In the order they started: a slow run of an older commit does not repair a newer one.
            attempts.each do |attempt|
              next unless attempt.branch == repository.default_branch && known.includes?({id, attempt.name})
              red.hear(attempt).try { |span| repairs << {attempt.finished, span} }
            end
            red.since(@period.now).try { |since| broken << Broken.new(repository, @period.now - since) }
          end
          {repairs, broken.sort_by! { |each| -each.since }}
        end
      end

      # What fails on one default branch while its checks report, oldest first.
      class Red
        @failing = {} of String => Time
        @since : Time?

        # How long the branch had been failing, when this attempt ends that.
        def hear(attempt : Attempt) : Time::Span?
          forget(attempt.finished)
          if attempt.outcome.failed?
            @since ||= attempt.finished
            @failing[attempt.name] = attempt.finished
            nil
          elsif attempt.outcome.passed? && @failing.delete(attempt.name) && @failing.empty?
            since = @since
            @since = nil
            since.try { |from| {attempt.finished - from, Time::Span.zero}.max }
          end
        end

        def since(now : Time) : Time?
          forget(now)
          @since
        end

        private def forget(now : Time) : Nil
          @failing.reject! { |_, at| now - at > FORGOTTEN }
          @since = nil if @failing.empty?
        end
      end
    end
  end
end
