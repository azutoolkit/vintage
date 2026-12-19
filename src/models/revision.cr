require "cql"

# One version of a review's change. `requested_ref` is what the author named (a branch or a commit id);
# `head_sha` and `base_sha` are what it resolved to once the mirror had been fetched.
class Revision
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :revisions

  PENDING = "pending"
  READY   = "ready"
  FAILED  = "failed"

  property review_id : Int64
  property number : Int32
  property requested_ref : String
  property head_sha : String?
  property base_sha : String?
  property author_name : String
  property state : String = Revision::PENDING
  property error : String?
  property files_count : Int32 = 0
  property additions : Int32 = 0
  property deletions : Int32 = 0
  property truncated : Bool = false
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @number : Int32, @requested_ref : String, @author_name : String)
  end

  def label : String
    "v#{number}"
  end

  def ready? : Bool
    state == READY
  end

  def pending? : Bool
    state == PENDING
  end

  def failed? : Bool
    state == FAILED
  end
end
