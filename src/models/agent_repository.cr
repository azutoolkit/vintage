require "cql"

class AgentRepository
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :agent_repositories

  property agent_id : Int64
  property repository_id : Int64
  property created_at : Time?
  property updated_at : Time?

  def initialize(@agent_id : Int64, @repository_id : Int64)
  end
end
