require "cql"

class Team
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :teams

  property organization_id : Int64
  property github_id : Int64
  property slug : String
  property name : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @github_id : Int64, @slug : String, @name : String)
  end
end
