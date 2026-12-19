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

  table :users do
    primary :id, Int64
    text :email, unique: true
    text :password_digest
    timestamps
  end
end
