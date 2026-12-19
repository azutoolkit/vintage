require "cql"

# One proposed change to one repository, shown as V-<number>. Its diff lives in its revisions.
class Review
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :reviews

  OPEN   = "open"
  LANDED = "landed"
  CLOSED = "closed"

  USER  = "user"
  AGENT = "agent"

  property organization_id : Int64
  property repository_id : Int64
  property number : Int32
  property title : String
  property intent : String = ""
  property why : String = ""
  property author_kind : String = Review::USER
  property author_name : String
  property author_user_id : Int64?
  property agent_id : Int64?
  property source_ref : String?
  property base_ref : String
  property parent_review_id : Int64?
  property status : String = Review::OPEN
  property revision_count : Int32 = 0
  # Set when someone asked for the review to be landed; the landing queue takes it from there.
  property land_requested_at : Time?
  property land_requested_by : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @repository_id : Int64, @number : Int32, @title : String,
                 @author_name : String, @base_ref : String)
  end

  def label : String
    "V-#{number}"
  end

  def open? : Bool
    status == OPEN
  end

  def by_agent? : Bool
    author_kind == AGENT
  end
end
