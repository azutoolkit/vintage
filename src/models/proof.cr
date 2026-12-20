require "cql"
require "json"

# How one revision proved itself: the commits Vintage built, which CI ran, and what they showed. Written only by
# `Vintage::Proofs`.
class Proof
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :proofs

  FIX      = "fix"
  REFACTOR = "refactor"
  KINDS    = [FIX, REFACTOR]

  # The commits are being made and pushed.
  BUILDING = "building"
  # CI is running on them.
  TESTING   = "testing"
  PROVED    = "proved"
  UNPROVED  = "unproved"
  CANCELLED = "cancelled"

  LIVE = [BUILDING, TESTING]

  property review_id : Int64
  property revision_id : Int64
  property repository_id : Int64
  property kind : String
  # The test files, as a JSON array: those a fix is proved with. Empty for a refactor.
  property tests : String = "[]"
  # The default branch with only the tests added: CI must fail on it.
  property without_sha : String?
  # The default branch with the whole change merged: CI must pass on it.
  property with_sha : String?
  property state : String = Proof::BUILDING
  property reason : String?
  property finished_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @revision_id : Int64, @repository_id : Int64, @kind : String, @tests : String = "[]")
  end

  def test_paths : Array(String)
    Array(String).from_json(tests)
  rescue JSON::ParseException
    [] of String
  end

  def live? : Bool
    state.in?(LIVE)
  end

  def proved? : Bool
    state == PROVED
  end

  def fix? : Bool
    kind == FIX
  end
end
