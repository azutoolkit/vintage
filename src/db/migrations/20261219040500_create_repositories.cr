require "cql"

# The repositories the installation can reach. A repository GitHub no longer lists is kept with
# state "removed", so its reviews keep their history.
class CreateRepositories < CQL::Migration(20261219040500_i64)
  def change
    create_table :repositories do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      bigint :github_id, unique: true
      text :name
      text :full_name
      text :default_branch, default: "main"
      text :visibility, default: "private"
      boolean :archived, default: false
      boolean :landing_enabled, default: false
      text :state, default: "active"
      timestamps
      index [:organization_id, :name], name: "idx_repositories_org_name"
    end
  end
end
