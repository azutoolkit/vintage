require "cql"

class User
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :users

  property email : String
  property password_digest : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@email : String, @password_digest : String)
  end
end
