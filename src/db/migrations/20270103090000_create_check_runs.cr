# Every check run CI finished, one row per attempt, for the figures on the Insights page (`Vintage::Insights::CI`).
# `checks` keeps only the latest word on a commit, which is what landing asks; a re-run overwrites it.
class CreateCheckRuns < CQL::Migration(20270103090000_i64)
  # The runs GitHub told about before this table existed, read from the deliveries Vintage kept. PostgreSQL cannot
  # read a payload that spells out a NUL character: such a delivery is left out rather than stopping a deploy.
  HISTORY = <<-'SQL'
    WITH told AS MATERIALIZED (
      SELECT id, (payload::json #>> '{repository,id}')::bigint AS repository, payload::json -> 'check_run' AS run
      FROM webhook_deliveries WHERE event = 'check_run' AND action = 'completed' AND position('\u0000' IN payload) = 0
    )
    INSERT INTO check_runs (repository_id, github_id, suite_id, sha, branch, name, conclusion, started_at, finished_at, created_at, updated_at)
    SELECT DISTINCT ON (repositories.id, (run ->> 'id')::bigint)
      repositories.id, (run ->> 'id')::bigint, (run #>> '{check_suite,id}')::bigint, run ->> 'head_sha',
      COALESCE(run #>> '{check_suite,head_branch}', ''), left(run ->> 'name', 200), run ->> 'conclusion',
      (run ->> 'started_at')::timestamptz AT TIME ZONE 'UTC', (run ->> 'completed_at')::timestamptz AT TIME ZONE 'UTC', now(), now()
    FROM told JOIN repositories ON repositories.github_id = told.repository
    WHERE run ->> 'id' IS NOT NULL AND run ->> 'head_sha' IS NOT NULL AND run ->> 'name' IS NOT NULL
      AND run ->> 'conclusion' IS NOT NULL AND run ->> 'started_at' IS NOT NULL AND run ->> 'completed_at' IS NOT NULL
    ORDER BY repositories.id, (run ->> 'id')::bigint, told.id DESC
    ON CONFLICT (repository_id, github_id) DO NOTHING
    SQL

  def change
    create_table :check_runs do
      primary :id, Int64, auto_increment: true
      references :repository, on_delete: :cascade, index: false
      bigint :github_id
      bigint :suite_id, null: true
      text :sha
      text :branch, default: ""
      text :name
      text :conclusion
      timestamp :started_at
      timestamp :finished_at
      timestamps
      index [:repository_id, :github_id], unique: true, name: "uq_check_runs_run"
      index [:repository_id, :started_at], name: "idx_check_runs_repository_started"
    end

    reversible do |dir|
      dir.up { execute HISTORY }
      dir.down { }
    end
  end
end
