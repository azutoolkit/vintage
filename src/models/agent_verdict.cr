require "cql"

# A reviewer agent's verdict on one revision of a review it did not open. Written only by
# `Vintage::Agents::Operations#give_verdict`.
class AgentVerdict
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :agent_verdicts

  APPROVE = "approve"
  CHANGES = "changes"
  COMMENT = "comment"
  ALL     = [APPROVE, CHANGES, COMMENT]

  SUMMARY_MAX = 2000

  property organization_id : Int64
  property review_id : Int64
  property revision_id : Int64
  property agent_id : Int64
  # The review task it answered, when there was one.
  property task_id : Int64?
  property verdict : String
  property summary : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @review_id : Int64, @revision_id : Int64, @agent_id : Int64,
                 @verdict : String, @summary : String)
  end

  def approve? : Bool
    verdict == APPROVE
  end
end
