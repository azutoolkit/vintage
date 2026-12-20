module Vintage
  module Landing
    # Whether a default branch is healthy, read from what CI said about its newest commits.
    #
    # When the newest commit fails, the suspects are the commits since the last one that passed: the oldest
    # failing commit and whatever CI did not test below it. One suspect is the culprit. Several mean CI skipped
    # commits (a direct push of many), and a person picks.
    record Health, state : String, suspects : Array(Board::Commit) do
      PASSING = "passing"
      FAILING = "failing"
      RUNNING = "running"
      UNKNOWN = "unknown"

      def self.of(commits : Array(Board::Commit)) : Health
        tip = commits.first? || return new(UNKNOWN, [] of Board::Commit)
        return new(PASSING, [] of Board::Commit) if tip.verdict.passed?
        return new(tip.verdict.pending? ? RUNNING : UNKNOWN, [] of Board::Commit) unless tip.verdict.failed?

        good = commits.index(&.verdict.passed?)
        return new(FAILING, [] of Board::Commit) unless good
        since = commits[0, good]
        oldest = since.rindex(&.verdict.failed?) || 0
        new(FAILING, since[oldest..])
      end

      def failing? : Bool
        state == FAILING
      end

      def sentence(branch : String) : String
        case suspects.size
        when 0 then "No commit among the newest ones passed, so where it started is further back."
        when 1 then "It started failing with #{suspects.first.sha[0, 7]}."
        else        "It started failing somewhere in these #{suspects.size} commits. CI did not run on each of them."
        end
      end

      # Says once, in the repository's feed, that a commit on the default branch failed a check, and looks for
      # the commit it started with when CI did not say (`Bisect`).
      def self.noticed(repository : Repository, sha : String, name : String) : Nil
        return unless repository.landing_enabled && Board.tip(repository) == sha
        line = "#{repository.default_branch} is failing: the check #{name} failed on #{sha[0, 7]}."
        unless LandingEvent.where(repository_id: repository.id.not_nil!, kind: "red", line: line).exists?
          Feed.add(repository, "red", line)
          Notify.red(repository, sha, line)
          Agents::Trust.red(repository, sha)
        end
        # Also when the failure was known: a search starts once per failing commit, and only while none runs.
        Bisect.consider(repository)
      end
    end
  end
end
