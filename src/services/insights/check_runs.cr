module Vintage
  module Insights
    # Keeps what CI finished, for the Insights page only: nothing that decides a landing reads it.
    module CheckRuns
      # Safe to repeat: the webhook and the poller may both tell about a run.
      def self.keep(repository : Repository, sha : String, branch : String, run : GitHub::FinishedRun) : Nil
        return unless sha.matches?(Git::SHA) && !run.name.strip.empty?
        VintageDB.exec_query do |connection|
          connection.exec(<<-SQL, repository.id.not_nil!, run.id, run.suite_id, sha, branch[0, 255], run.name.strip[0, 200], run.conclusion[0, 50], run.started_at, run.finished_at)
            INSERT INTO check_runs (repository_id, github_id, suite_id, sha, branch, name, conclusion, started_at, finished_at, created_at, updated_at)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, now(), now())
            ON CONFLICT (repository_id, github_id) DO UPDATE SET conclusion = $7, started_at = $8, finished_at = $9, updated_at = now()
            SQL
        end
      end
    end
  end
end
