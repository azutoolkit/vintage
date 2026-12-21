require "cql"

# Work a person asked an agent to do. See `Vintage::Agents::Tasks` for how it moves between states.
class AgentTask
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :agent_tasks

  QUEUED  = "queued"
  CLAIMED = "claimed"
  DONE    = "done"
  FAILED  = "failed"

  INSTRUCTION = "instruction"
  CONFLICT    = "conflict"
  # Its change failed CI when it was tested for landing.
  CHECKS = "checks"

  # A change that did not prove itself (`Vintage::Proofs`).
  PROOF = "proof"

  # Read another agent's review and give a verdict (`Vintage::Agents::Reviewers`).
  REVIEW = "review"

  # Tasks that hand a change back because it did not land.
  LANDING_REPAIRS = [CONFLICT, CHECKS]

  property organization_id : Int64
  property review_id : Int64
  property thread_id : Int64?
  property comment_id : Int64?
  property agent_id : Int64
  property kind : String = AgentTask::INSTRUCTION
  property round : Int32 = 1
  property state : String = AgentTask::QUEUED
  property instruction : String
  # The agent's last status line while it works.
  property progress : String?
  property failure : String?
  property result_revision_id : Int64?
  # A person's login, or `policy:<rule>` when a policy rule asked for a review.
  property requested_by : String?
  # The batch of comments it came in (`ReviewBatch`): an agent is handed a batch's tasks together.
  property batch_id : Int64?
  # The watch of its current claim (azu/runs run `agent-task`, `Vintage::Agents::Quiet`), and how often it was
  # taken back from an agent that went quiet.
  property run_id : String?
  property releases : Int32? = 0
  property claimed_at : Time?
  property finished_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @review_id : Int64, @agent_id : Int64, @instruction : String)
  end

  def review? : Bool
    kind == REVIEW
  end

  def live? : Bool
    state == QUEUED || state == CLAIMED
  end
end
