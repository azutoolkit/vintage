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

  # Where a review was opened: in Vintage, or on GitHub as a pull request Vintage adopted.
  VINTAGE = "vintage"
  GITHUB  = "github"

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
  property origin : String = Review::VINTAGE
  # The GitHub pull request this review is mirrored as (`PullRequests::Publish` keeps it in step).
  property pull_number : Int32?
  property pull_state : String?
  # The branch Vintage pushed for the pull request, when the review follows no branch of its own.
  property pull_branch : String?
  property pull_digest : String?
  property pull_error : String?
  # How the change proves itself (`Proof::FIX` or `Proof::REFACTOR`), when its author said; `proof_tests` is the
  # JSON array of test files a fix is proved with. Every revision is proved again with them.
  property proof_kind : String?
  property proof_tests : String?
  # Set only by `Landing::Revert`: the commit this review takes back out, and the commit Vintage built to do it.
  property reverts_sha : String?
  property revert_commit : String?
  property closed_at : Time?
  property closed_by : String?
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

  def closed? : Bool
    status == CLOSED
  end

  def by_agent? : Bool
    author_kind == AGENT
  end
end
