require "cql"

# What a model read in one revision, against the repository's `INVARIANTS.md`. Written only by
# `Vintage::Invariants::Check`. It informs: nothing is decided from it.
class InvariantCheck
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :invariant_checks

  # Waiting for the worker, or being read.
  PENDING = "pending"
  DONE    = "done"
  # Nothing was sent: there was nothing to check against, or the change is mechanical.
  SKIPPED = "skipped"
  # Nothing was sent: the change or the invariants are too large to send whole.
  TOO_LARGE = "too_large"
  # The provider declined to answer.
  REFUSED = "refused"
  FAILED  = "failed"

  property review_id : Int64
  property revision_id : Int64
  property state : String = InvariantCheck::PENDING
  # Why it was skipped or failed, as a sentence.
  property reason : String?
  property summary : String?
  # `Vintage::Invariants::Finding`s as JSON.
  property findings : String?
  property provider : String?
  property model : String?
  property files_sent : Int32 = 0
  # Files the organization hides from someone: they are never sent.
  property files_left_out : Int32 = 0
  # A digest of what the review said when this was sent (`Vintage::Invariants.said`); nil when nothing was sent.
  property described : String?
  property input_tokens : Int32 = 0
  property output_tokens : Int32 = 0
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @revision_id : Int64)
  end

  def pending? : Bool
    state == PENDING
  end

  def done? : Bool
    state == DONE
  end
end
