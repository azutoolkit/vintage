require "cql"

# Comments one person sent together on a review, with what they said about the change as a whole.
class ReviewBatch
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :review_batches

  property review_id : Int64
  property author_name : String
  property author_user_id : Int64?
  # True when the batch was handed to the review's agent.
  property to_agent : Bool = false
  property summary : String?
  property comments_count : Int32 = 0
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @author_name : String)
  end
end
