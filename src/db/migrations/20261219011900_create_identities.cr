require "cql"

# Migration to create identities table
# Generated at 2026-12-19 01:18:59 UTC
class CreateIdentities < CQL::Migration(20261219011900_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :identities do
      primary :id, Int64, auto_increment: true
      column :user_id, Int64
      text :provider
      text :uid
      text :provider_uid, unique: true
      timestamps
    end
  end
end
