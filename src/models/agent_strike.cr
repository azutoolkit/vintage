require "cql"

# One time an agent lost the trust it had earned. Written only by `Vintage::Agents::Trust.strike`.
class AgentStrike
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :agent_strikes

  # A landed change of the agent's was reverted.
  REVERT = "revert"
  # The default branch went red on a commit the agent landed on its own.
  RED = "red"
  # A person took the trust away.
  WITHDRAWN = "withdrawn"
  KINDS     = [REVERT, RED, WITHDRAWN]

  property organization_id : Int64
  property agent_id : Int64
  # The agent's review the strike is about, when there is one.
  property review_id : Int64?
  property kind : String
  property sha : String?
  # Who withdrew the trust.
  property by_login : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @agent_id : Int64, @kind : String, @review_id : Int64? = nil,
                 @sha : String? = nil, @by_login : String? = nil)
  end
end
