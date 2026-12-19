require "cql"

class CreateTeams < CQL::Migration(20261219040400_i64)
  def change
    create_table :teams do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      bigint :github_id
      text :slug
      text :name
      timestamps
      index [:organization_id, :github_id], unique: true, name: "uq_teams_org_github"
    end

    create_table :team_members do
      primary :id, Int64, auto_increment: true
      references :team, on_delete: :cascade
      bigint :github_user_id, index: true
      text :login
      timestamps
      index [:team_id, :github_user_id], unique: true, name: "uq_team_members_team_user"
    end
  end
end
