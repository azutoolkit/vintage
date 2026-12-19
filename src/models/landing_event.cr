require "cql"

# One line of a repository's landing feed.
class LandingEvent
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :landing_events

  property organization_id : Int64
  property repository_id : Int64
  property review_id : Int64?
  property kind : String
  property line : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @repository_id : Int64, @kind : String, @line : String)
  end
end
