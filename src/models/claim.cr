require "cql"

# One statement the author makes about a review's change. `path` and `line` point at the new code it is about.
class Claim
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :claims

  property review_id : Int64
  property position : Int32
  property body : String
  property path : String?
  property line : Int32?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @position : Int32, @body : String, @path : String? = nil, @line : Int32? = nil)
  end
end
