require "cql"

# Whether one revision still merges into the branch its review is for. Written only by
# `Vintage::Conflicts::Detect`, one row per review: ask `Vintage::Conflicts.of`, which knows when a row is about
# an older revision.
class ReviewConflict
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :review_conflicts

  CLEAN    = "clean"
  CONFLICT = "conflict"

  property review_id : Int64
  property revision_id : Int64
  # The commit of the target branch the revision was merged with.
  property target_sha : String
  property state : String = ReviewConflict::CLEAN
  # The files that conflict, as a JSON array.
  property paths : String = "[]"
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @revision_id : Int64, @target_sha : String)
  end

  def conflict? : Bool
    state == CONFLICT
  end

  def files : Array(String)
    Array(String).from_json(paths)
  end
end
