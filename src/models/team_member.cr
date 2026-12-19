require "cql"

class TeamMember
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :team_members

  property team_id : Int64
  property github_user_id : Int64
  property login : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@team_id : Int64, @github_user_id : Int64, @login : String)
  end
end
