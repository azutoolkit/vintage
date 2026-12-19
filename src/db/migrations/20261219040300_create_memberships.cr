require "cql"

# Who belongs to an organization, as GitHub reports it. A person is matched by GitHub id, so a member
# exists here before they ever sign in.
class CreateMemberships < CQL::Migration(20261219040300_i64)
  def change
    create_table :memberships do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      bigint :github_user_id, index: true
      text :login
      text :avatar_url, null: true
      text :role, default: "member"
      timestamps
      index [:organization_id, :github_user_id], unique: true, name: "uq_memberships_org_user"
    end
  end
end
