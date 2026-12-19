require "cql"

# What CI said about one commit under one name.
class Check
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :checks

  PENDING = "pending"
  PASSED  = "passed"
  FAILED  = "failed"

  property repository_id : Int64
  property sha : String
  property name : String
  property state : String = Check::PENDING
  property summary : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@repository_id : Int64, @sha : String, @name : String)
  end
end
