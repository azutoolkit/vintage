require "cql"

# A comment someone is still collecting on a review. Nobody but its author reads it; `Vintage::Threads::Batch`
# turns it into a thread when the batch is sent.
class DraftComment
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :draft_comments

  property review_id : Int64
  property revision_id : Int64
  property user_id : Int64
  property path : String?
  property side : String = ReviewThread::NEW_SIDE
  property line : Int32?
  property body : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @revision_id : Int64, @user_id : Int64, @body : String)
  end
end
