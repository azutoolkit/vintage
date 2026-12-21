require "cql"

# One message in a thread.
class Comment
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :comments

  property thread_id : Int64
  property review_id : Int64
  property author_kind : String = Review::USER
  property author_name : String
  property author_user_id : Int64?
  property agent_id : Int64?
  property body : String
  # True for a message that asked the review's agent to change something.
  property instruction : Bool = false
  # Set when the comment was deleted while others had replied: its text is gone, the row holds the thread together.
  property deleted_by : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@thread_id : Int64, @review_id : Int64, @author_name : String, @body : String)
  end

  def erased? : Bool
    !deleted_by.nil?
  end

  def by_agent? : Bool
    author_kind == Review::AGENT
  end
end
