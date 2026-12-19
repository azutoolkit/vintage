require "cql"

# An instance-wide setting. Read and write through `Vintage::Settings`, which seals the secret ones.
class Setting
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :settings

  property key : String
  property value : String
  property sealed : Bool = false
  property created_at : Time?
  property updated_at : Time?

  def initialize(@key : String, @value : String, @sealed : Bool = false)
  end
end
