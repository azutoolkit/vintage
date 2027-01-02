# Generated from the database by `azu db:migrate` and `azu db:rollback`: do not edit, change it with a migration.
# URL, adapter and pool settings come from CQL.config (src/initializers/cql_config.cr).
VintageDB = Azu::CQL.schema :vintage_db do
  table :agent_repositories do
    primary :id, Int64
    bigint :agent_id
    bigint :repository_id
    timestamps
    index [:agent_id]
    index [:agent_id, :repository_id], unique: true, name: "uq_agent_repositories"
    foreign_key [:agent_id], references: :agents, references_columns: [:id], on_delete: :cascade
  end

  table :agent_strikes do
    primary :id, Int64
    bigint :organization_id
    bigint :agent_id
    bigint :review_id, null: true
    text :kind
    text :sha, null: true
    text :by_login, null: true
    timestamps
    index [:agent_id, :created_at], name: "idx_agent_strikes_agent"
    index [:agent_id]
    index [:organization_id]
    foreign_key [:agent_id], references: :agents, references_columns: [:id], on_delete: :cascade
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
  end

  table :agent_tasks do
    primary :id, Int64
    bigint :organization_id
    bigint :review_id
    bigint :thread_id, null: true
    bigint :comment_id, null: true
    bigint :agent_id
    text :kind, default: "'instruction'::character varying"
    integer :round, default: "1"
    text :state, default: "'queued'::character varying"
    text :instruction
    text :progress, null: true
    text :failure, null: true
    bigint :result_revision_id, null: true
    timestamp :claimed_at, null: true
    timestamp :finished_at, null: true
    text :requested_by, null: true
    bigint :batch_id, null: true
    text :run_id, null: true
    integer :releases, null: true, default: "0"
    timestamps
    index [:agent_id, :state], name: "idx_agent_tasks_agent_state"
    index [:review_id]
    index [:thread_id], name: "idx_agent_tasks_thread"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :agent_verdicts do
    primary :id, Int64
    bigint :organization_id
    bigint :review_id
    bigint :revision_id
    bigint :agent_id
    bigint :task_id, null: true
    text :verdict
    text :summary
    timestamps
    index [:agent_id]
    index [:organization_id]
    index [:review_id]
    index [:revision_id]
    index [:revision_id, :agent_id], unique: true, name: "uq_agent_verdicts_revision_agent"
    foreign_key [:agent_id], references: :agents, references_columns: [:id], on_delete: :cascade
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :agents do
    primary :id, Int64
    bigint :organization_id
    text :name
    bigint :supervisor_github_id
    text :supervisor_login
    boolean :all_repositories, default: "true"
    text :token_digest, unique: true
    text :token_hint
    text :state, default: "'active'::character varying"
    text :client, null: true
    text :created_by
    timestamp :last_seen_at, null: true
    timestamp :revoked_at, null: true
    timestamps
    index [:organization_id, :name], unique: true, name: "uq_agents_organization_name"
  end

  table :approvals do
    primary :id, Int64
    bigint :review_id
    bigint :revision_id
    bigint :github_user_id
    text :login
    bigint :user_id, null: true
    timestamps
    index [:review_id]
    index [:revision_id]
    index [:revision_id, :github_user_id], unique: true, name: "uq_approvals_revision_person"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :bisections do
    primary :id, Int64
    bigint :repository_id
    text :bad_sha
    text :suspects
    integer :candidates
    text :testing_sha, null: true
    integer :steps, default: "0"
    text :state
    text :culprit_sha, null: true
    bigint :revert_review_id, null: true
    text :reason, null: true
    timestamp :finished_at, null: true
    timestamps
    index [:repository_id]
    index [:repository_id, :state], name: "idx_bisections_repository_state"
    index [:repository_id, :bad_sha], unique: true, name: "uq_bisections_repository_bad"
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :check_runs do
    primary :id, Int64
    bigint :repository_id
    bigint :github_id
    bigint :suite_id, null: true
    text :sha
    text :branch, default: "''::character varying"
    text :name
    text :conclusion
    timestamp :started_at
    timestamp :finished_at
    timestamps
    index [:repository_id, :started_at], name: "idx_check_runs_repository_started"
    index [:repository_id, :github_id], unique: true, name: "uq_check_runs_run"
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :checks do
    primary :id, Int64
    bigint :repository_id
    text :sha
    text :name
    text :state, default: "'pending'::character varying"
    text :summary, null: true
    timestamps
    index [:repository_id]
    index [:repository_id, :sha, :name], unique: true, name: "uq_checks_commit_name"
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :claims do
    primary :id, Int64
    bigint :review_id
    integer :position
    text :body
    text :path, null: true
    integer :line, null: true
    timestamps
    index [:review_id]
    index [:review_id, :position], name: "idx_claims_review_position"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :comments do
    primary :id, Int64
    bigint :thread_id
    bigint :review_id
    text :author_kind, default: "'user'::character varying"
    text :author_name
    bigint :author_user_id, null: true
    bigint :agent_id, null: true
    text :body
    boolean :instruction, default: "false"
    text :deleted_by, null: true
    timestamps
    index [:thread_id, :id], name: "idx_comments_thread"
    index [:thread_id]
    foreign_key [:thread_id], references: :threads, references_columns: [:id], on_delete: :cascade
  end

  table :conflict_resolutions do
    primary :id, Int64
    bigint :review_id
    bigint :user_id
    text :name
    text :answers, sql_type: :text, default: "'{}'::text"
    boolean :typed, default: "false"
    text :commit_sha, default: "''::character varying"
    timestamps
    index [:review_id]
    index [:user_id]
    index [:review_id, :user_id, :commit_sha], unique: true, name: "uq_conflict_resolutions_draft"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:user_id], references: :users, references_columns: [:id], on_delete: :cascade
  end

  table :conflict_suggestions do
    primary :id, Int64
    bigint :review_id
    text :head_sha
    text :target_sha
    text :state, default: "'pending'::character varying"
    text :reason, null: true
    text :answers, sql_type: :text, default: "'{}'::text"
    text :provider, null: true
    text :model, null: true
    integer :input_tokens, default: "0"
    integer :output_tokens, default: "0"
    timestamps
    index [:review_id]
    index [:review_id, :head_sha, :target_sha], unique: true, name: "uq_conflict_suggestions_commits"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :cql_schema_migrations do
    primary :id, Int32
    text :name
    bigint :version, unique: true
    text :created_at, null: true
    text :updated_at, null: true
  end

  table :dashboard_changes do
    primary :id, Int64
    text :change_key
    text :session_key
    text :person
    text :kind
    text :what
    text :signed_by
    text :signed_key
    timestamp :finished_at, null: true
    boolean :succeeded, null: true
    text :error, null: true
    timestamps
    index [:session_key]
    index [:change_key], unique: true, name: "uq_dashboard_changes_key"
  end

  table :dashboard_sessions do
    primary :id, Int64
    text :session_key
    text :person
    text :person_key
    text :approver
    text :approver_key
    text :approval
    text :reason
    text :ticket, null: true
    text :client_address, null: true
    timestamp :ended_at, null: true
    text :ended_because, null: true
    timestamps
    index [:session_key], unique: true, name: "uq_dashboard_sessions_key"
  end

  table :draft_comments do
    primary :id, Int64
    bigint :review_id
    bigint :revision_id
    bigint :user_id
    text :path, null: true
    text :side, default: "'new'::character varying"
    integer :line, null: true
    text :body
    timestamps
    index [:review_id]
    index [:review_id, :user_id], name: "idx_draft_comments_review_user"
    index [:revision_id]
    index [:user_id]
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
    foreign_key [:user_id], references: :users, references_columns: [:id], on_delete: :cascade
  end

  table :identities do
    primary :id, Int64
    bigint :user_id
    text :provider
    text :uid
    text :provider_uid, unique: true
    timestamps
  end

  table :invariant_checks do
    primary :id, Int64
    bigint :review_id
    bigint :revision_id
    text :state, default: "'pending'::character varying"
    text :reason, null: true
    text :summary, null: true
    text :findings, null: true
    text :provider, null: true
    text :model, null: true
    integer :files_sent, default: "0"
    integer :files_left_out, default: "0"
    integer :input_tokens, default: "0"
    integer :output_tokens, default: "0"
    text :described, null: true
    timestamps
    index [:review_id]
    index [:revision_id]
    index [:revision_id], unique: true, name: "uq_invariant_checks_revision"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :landing_batches do
    primary :id, Int64
    bigint :organization_id
    bigint :repository_id
    text :state, default: "'testing'::character varying"
    text :base_sha
    text :tip_sha
    text :ref
    text :failure, null: true
    timestamp :finished_at, null: true
    timestamp :waits_from, null: true
    timestamps
    index [:repository_id]
    index [:repository_id, :state], name: "idx_landing_batches_repository_state"
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :landing_events do
    primary :id, Int64
    bigint :organization_id
    bigint :repository_id
    bigint :review_id, null: true
    text :kind
    text :line
    timestamps
    index [:repository_id, :id], name: "idx_landing_events_repository"
    index [:repository_id]
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :landings do
    primary :id, Int64
    bigint :organization_id
    bigint :repository_id
    bigint :review_id
    bigint :revision_id
    bigint :batch_id, null: true
    text :state, default: "'queued'::character varying"
    text :requested_by
    boolean :solo, default: "false"
    text :merge_sha, null: true
    text :landed_sha, null: true
    text :failure, null: true
    timestamp :finished_at, null: true
    timestamps
    index [:repository_id, :state], name: "idx_landings_repository_state"
    index [:review_id], name: "idx_landings_review"
    index [:review_id]
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :memberships do
    primary :id, Int64
    bigint :organization_id
    bigint :github_user_id
    text :login
    text :avatar_url, null: true
    text :role, default: "'member'::character varying"
    timestamps
    index [:github_user_id]
    index [:organization_id]
    index [:organization_id, :github_user_id], unique: true, name: "uq_memberships_org_user"
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
  end

  table :notifications do
    primary :id, Int64
    bigint :organization_id
    bigint :github_user_id
    text :kind
    text :key
    text :line
    bigint :repository_id, null: true
    bigint :review_id, null: true
    timestamp :read_at, null: true
    timestamps
    index [:organization_id]
    index [:organization_id, :github_user_id, :id], name: "idx_notifications_person"
    index [:review_id], name: "idx_notifications_review"
    index [:github_user_id, :key], unique: true, name: "uq_notifications_person_event"
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
  end

  table :organizations do
    primary :id, Int64
    bigint :github_id, unique: true
    text :login
    text :slug, unique: true
    text :account_type, default: "'Organization'::character varying"
    text :avatar_url, null: true
    bigint :installation_id, null: true
    text :state, default: "'active'::character varying"
    integer :review_counter, default: "0"
    timestamp :synced_at, null: true
    text :policy, null: true
    timestamps
    index [:installation_id]
  end

  table :proofs do
    primary :id, Int64
    bigint :review_id
    bigint :revision_id
    bigint :repository_id
    text :kind
    text :tests
    text :without_sha, null: true
    text :with_sha, null: true
    text :state
    text :reason, null: true
    timestamp :finished_at, null: true
    timestamps
    index [:repository_id]
    index [:repository_id, :state], name: "idx_proofs_repository_state"
    index [:review_id]
    index [:revision_id]
    index [:revision_id], unique: true, name: "uq_proofs_revision"
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :repositories do
    primary :id, Int64
    bigint :organization_id
    bigint :github_id, unique: true
    text :name
    text :full_name
    text :default_branch, default: "'main'::character varying"
    text :visibility, default: "'private'::character varying"
    boolean :archived, default: "false"
    boolean :landing_enabled, default: "false"
    text :state, default: "'active'::character varying"
    timestamp :fetched_at, null: true
    text :fetch_error, null: true
    text :ci_mode, default: "'checks'::character varying"
    text :required_checks, default: "''::character varying"
    boolean :pull_requests, default: "false"
    boolean :bisect_enabled, default: "true"
    boolean :model_check, default: "false"
    text :github_checks, default: "''::character varying"
    timestamps
    index [:organization_id, :name], name: "idx_repositories_org_name"
    index [:organization_id]
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
  end

  table :review_batches do
    primary :id, Int64
    bigint :review_id
    text :author_name
    bigint :author_user_id, null: true
    boolean :to_agent, default: "false"
    text :summary, null: true
    integer :comments_count, default: "0"
    timestamps
    index [:review_id], name: "idx_review_batches_review"
    index [:review_id]
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :review_conflicts do
    primary :id, Int64
    bigint :review_id
    bigint :revision_id
    text :target_sha
    text :state, default: "'clean'::character varying"
    text :paths, default: "'[]'::character varying"
    timestamps
    index [:review_id]
    index [:revision_id]
    index [:review_id], unique: true, name: "uq_review_conflicts_review"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :reviews do
    primary :id, Int64
    bigint :organization_id
    bigint :repository_id
    integer :number
    text :title
    text :intent, sql_type: :text, default: "''::text"
    text :why, sql_type: :text, default: "''::text"
    text :author_kind, default: "'user'::character varying"
    text :author_name
    bigint :author_user_id, null: true
    bigint :agent_id, null: true
    text :source_ref, null: true
    text :base_ref
    bigint :parent_review_id, null: true
    text :status, default: "'open'::character varying"
    integer :revision_count, default: "0"
    timestamp :land_requested_at, null: true
    text :land_requested_by, null: true
    text :origin, default: "'vintage'::character varying"
    integer :pull_number, null: true
    text :pull_state, null: true
    text :pull_branch, null: true
    text :pull_digest, null: true
    text :pull_error, null: true
    timestamp :closed_at, null: true
    text :closed_by, null: true
    text :proof_kind, null: true
    text :proof_tests, null: true
    text :reverts_sha, null: true
    text :revert_commit, null: true
    timestamps
    index [:organization_id, :status], name: "idx_reviews_org_status"
    index [:organization_id]
    index [:repository_id]
    index [:repository_id, :source_ref], name: "idx_reviews_repository_source"
    index [:organization_id, :number], unique: true, name: "uq_reviews_org_number"
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
    foreign_key [:repository_id], references: :repositories, references_columns: [:id], on_delete: :cascade
  end

  table :revision_files do
    primary :id, Int64
    bigint :revision_id
    integer :position
    text :path, sql_type: :text
    text :old_path, sql_type: :text, null: true
    text :change
    integer :additions, default: "0"
    integer :deletions, default: "0"
    boolean :is_binary, default: "false"
    boolean :too_large, default: "false"
    json :hunks, null: true
    text :risk, null: true
    text :tags, null: true
    index [:revision_id]
    index [:revision_id, :position], name: "idx_revision_files_revision_position"
    foreign_key [:revision_id], references: :revisions, references_columns: [:id], on_delete: :cascade
  end

  table :revisions do
    primary :id, Int64
    bigint :review_id
    integer :number
    text :requested_ref
    text :head_sha, null: true
    text :base_sha, null: true
    text :author_name
    text :state, default: "'pending'::character varying"
    text :error, null: true
    integer :files_count, default: "0"
    integer :additions, default: "0"
    integer :deletions, default: "0"
    boolean :truncated, default: "false"
    text :risk, null: true
    text :tags, null: true
    text :note, null: true
    integer :risky_hunks, null: true, default: "0"
    integer :classified, null: true, default: "0"
    text :repository_policy, null: true
    text :requirements, null: true
    text :policy_digest, null: true
    text :intent_findings, null: true
    integer :intent_checked, default: "0"
    timestamps
    index [:review_id]
    index [:review_id, :number], unique: true, name: "uq_revisions_review_number"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :seed_versions do
    primary :seed_name, String, auto_increment: false
    text :executed_at
  end

  table :settings do
    primary :id, Int64
    text :key, unique: true
    text :value, sql_type: :text
    boolean :sealed, default: "false"
    timestamps
  end

  table :team_members do
    primary :id, Int64
    bigint :team_id
    bigint :github_user_id
    text :login
    timestamps
    index [:github_user_id]
    index [:team_id]
    index [:team_id, :github_user_id], unique: true, name: "uq_team_members_team_user"
    foreign_key [:team_id], references: :teams, references_columns: [:id], on_delete: :cascade
  end

  table :teams do
    primary :id, Int64
    bigint :organization_id
    bigint :github_id
    text :slug
    text :name
    timestamps
    index [:organization_id]
    index [:organization_id, :github_id], unique: true, name: "uq_teams_org_github"
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
  end

  table :threads do
    primary :id, Int64
    bigint :organization_id
    bigint :review_id
    bigint :revision_id
    bigint :origin_revision_id
    text :path, null: true
    text :origin_path, null: true
    text :side, default: "'new'::character varying"
    integer :line, null: true
    integer :origin_line, null: true
    text :snippet, null: true
    boolean :outdated, default: "false"
    text :state, default: "'open'::character varying"
    text :author_kind, default: "'user'::character varying"
    text :author_name
    bigint :author_user_id, null: true
    bigint :agent_id, null: true
    text :resolved_by, null: true
    integer :comments_count, default: "0"
    bigint :batch_id, null: true
    timestamps
    index [:review_id]
    index [:review_id, :state], name: "idx_threads_review_state"
    foreign_key [:review_id], references: :reviews, references_columns: [:id], on_delete: :cascade
  end

  table :users do
    primary :id, Int64
    text :email, unique: true
    text :password_digest
    bigint :github_id, null: true
    text :login, null: true
    text :name, null: true
    text :avatar_url, null: true
    text :diff_view, default: "'unified'::character varying"
    timestamps
    index [:github_id], unique: true
  end

  table :webhook_deliveries do
    primary :id, Int64
    text :delivery_id, unique: true
    text :event
    text :action, null: true
    bigint :installation_id, null: true
    text :payload, sql_type: :text
    text :state, default: "'received'::character varying"
    text :error, null: true
    timestamp :processed_at, null: true
    timestamps
  end
end
