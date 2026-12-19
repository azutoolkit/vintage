# Generated from the database by `azu db:migrate` and `azu db:rollback`: do not edit, change it with a migration.
# URL, adapter and pool settings come from CQL.config (src/initializers/cql_config.cr).
VintageDB = Azu::CQL.schema :vintage_db do
  table :cql_schema_migrations do
    primary :id, Int32
    text :name
    bigint :version, unique: true
    text :created_at, null: true
    text :updated_at, null: true
  end

  table :identities do
    primary :id, Int64
    bigint :user_id
    text :provider
    text :uid
    text :provider_uid, unique: true
    timestamps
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
    timestamps
    index [:installation_id]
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
    timestamps
    index [:organization_id, :name], name: "idx_repositories_org_name"
    index [:organization_id]
    foreign_key [:organization_id], references: :organizations, references_columns: [:id], on_delete: :cascade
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

  table :users do
    primary :id, Int64
    text :email, unique: true
    text :password_digest
    bigint :github_id, null: true
    text :login, null: true
    text :name, null: true
    text :avatar_url, null: true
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
