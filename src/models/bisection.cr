require "cql"
require "json"

# One search for the commit a default branch started failing with. Written only by `Vintage::Landing::Bisect`.
class Bisection
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :bisections

  # CI is running on a commit of the range, or is about to.
  RUNNING = "running"
  # One commit is left: `culprit_sha`.
  FOUND = "found"
  # CI did not answer, or the commits could not be pushed.
  GAVE_UP = "gave_up"
  # The branch passes again, or the repository turned bisect off.
  CANCELLED = "cancelled"

  property repository_id : Int64
  # The oldest commit known to fail: the search is for a commit at or below it.
  property bad_sha : String
  # The commits still in range as a JSON array, oldest first. The last one is known to fail.
  property suspects : String
  # How many commits were in range when the search started.
  property candidates : Int32
  property testing_sha : String?
  # How many commits CI was asked about.
  property steps : Int32 = 0
  property state : String = Bisection::RUNNING
  property culprit_sha : String?
  property revert_review_id : Int64?
  property reason : String?
  property finished_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@repository_id : Int64, @bad_sha : String, @suspects : String, @candidates : Int32)
  end

  def range : Array(String)
    Array(String).from_json(suspects)
  rescue JSON::ParseException
    [] of String
  end

  def running? : Bool
    state == RUNNING
  end

  def found? : Bool
    state == FOUND
  end
end
