require "cql"

class Identity
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :identities

  property user_id : Int64
  property provider : String
  property uid : String
  property provider_uid : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@user_id : Int64, @provider : String, @uid : String, @provider_uid : String)
  end
end
