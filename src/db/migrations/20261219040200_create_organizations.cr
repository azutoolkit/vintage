require "cql"

# One row per GitHub account the app is installed on. The installation lives on the row: an account has one.
class CreateOrganizations < CQL::Migration(20261219040200_i64)
  def change
    create_table :organizations do
      primary :id, Int64, auto_increment: true
      bigint :github_id, unique: true
      text :login
      text :slug, unique: true
      text :account_type, default: "Organization"
      text :avatar_url, null: true
      bigint :installation_id, null: true, index: true
      text :state, default: "active"
      integer :review_counter, default: 0
      timestamp :synced_at, null: true
      timestamps
    end
  end
end
