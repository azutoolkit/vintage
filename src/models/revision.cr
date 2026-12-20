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
  # The classifier's result: see `Vintage::Semantic`. `tags` is comma separated.
  property risk : String?
  property tags : String?
  property note : String?
  property risky_hunks : Int32 = 0
  property classified : Int32 = 0
  # The repository's `.vintage/policy.yml` at the base commit, the evaluated requirements as JSON
  # (`Vintage::Policy::Requirements`) and a digest of the rules that produced them.
  property repository_policy : String?
  property requirements : String?
  property policy_digest : String?
  # What the change does beyond what its review says, as JSON (`Vintage::Intent::Finding`), and the version of the
  # rules that found it; 0 until it is checked, and again whenever the review's words or the tags change.
  property intent_findings : String?
  property intent_checked : Int32 = 0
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
