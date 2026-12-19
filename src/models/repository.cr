require "cql"

class Repository
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :repositories

  ACTIVE  = "active"
  REMOVED = "removed"

  property organization_id : Int64
  property github_id : Int64
  property name : String
  property full_name : String
  property default_branch : String = "main"
  property visibility : String = "private"
  property archived : Bool = false
  property landing_enabled : Bool = false
  property state : String = Repository::ACTIVE
  property fetched_at : Time?
  property fetch_error : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @github_id : Int64, @name : String, @full_name : String)
  end

  def private? : Bool
    visibility != "public"
  end
end
