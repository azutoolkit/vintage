require "cql"

# A conversation on a review, about one line of the change or about the change as a whole. Named
# `ReviewThread` because `Thread` is Crystal's own.
class ReviewThread
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :threads

  OPEN     = "open"
  RESOLVED = "resolved"

  # The line as the change leaves it, or a line the change removes.
  NEW_SIDE = "new"
  OLD_SIDE = "old"

  property organization_id : Int64
  property review_id : Int64
  # Where the thread is now: a revision, and for a thread about a line, the file and the line in it.
  property revision_id : Int64
  property path : String?
  property side : String = ReviewThread::NEW_SIDE
  property line : Int32?
  # Where it was written, and the text of that line then.
  property origin_revision_id : Int64
  property origin_path : String?
  property origin_line : Int32?
  property snippet : String?
  # True once the line it was about changed or went away in a later revision.
  property outdated : Bool = false
  property state : String = ReviewThread::OPEN
  property author_kind : String = Review::USER
  property author_name : String
  property author_user_id : Int64?
  property agent_id : Int64?
  property resolved_by : String?
  # The batch it was sent in (`ReviewBatch`), when it was.
  property batch_id : Int64?
  property comments_count : Int32 = 0
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @review_id : Int64, @revision_id : Int64, @author_name : String)
    @origin_revision_id = @revision_id
  end

  def open? : Bool
    state == OPEN
  end

  def about_a_line? : Bool
    !path.nil? && !line.nil?
  end
end
