require "cql"

# What a model proposed for the conflicts of a review at two commits. Written only by `Vintage::Conflicts::Suggest`. It
# informs: a person takes a proposal or does not.
class ConflictSuggestion
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :conflict_suggestions

  # Waiting for the worker, or for the provider.
  PENDING = "pending"
  DONE    = "done"
  FAILED  = "failed"

  property review_id : Int64
  property head_sha : String
  property target_sha : String
  property state : String = ConflictSuggestion::PENDING
  # Why there is no proposal, as a sentence.
  property reason : String?
  # `Vintage::Conflicts::Suggest::Proposal` by the key of its conflict, as JSON.
  property answers : String = "{}"
  property provider : String?
  property model : String?
  property input_tokens : Int32 = 0
  property output_tokens : Int32 = 0
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @head_sha : String, @target_sha : String)
  end

  def pending? : Bool
    state == PENDING
  end
end
