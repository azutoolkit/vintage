require "cql"

# What one person decided about the conflicts of a review. Written only by `Vintage::Conflicts::Draft` and
# `Vintage::Conflicts::Commit`; while `commit_sha` is empty it is a draft nobody else sees.
class ConflictResolution
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :conflict_resolutions

  property review_id : Int64
  property user_id : Int64
  # What the interface calls the person.
  property name : String
  # `Vintage::Conflicts::Answer` by the key of its conflict, as JSON.
  property answers : String = "{}"
  # Whether the committed merge holds lines this person wrote, not only lines one of the sides had.
  property typed : Bool = false
  property commit_sha : String = ""
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @user_id : Int64, @name : String)
  end
end
