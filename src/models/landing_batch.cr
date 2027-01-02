require "cql"

# Queued changes merged in order on top of the default branch and tested as one commit.
class LandingBatch
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :landing_batches

  TESTING = "testing"
  LANDED  = "landed"
  FAILED  = "failed"
  # The default branch moved, or a member changed, before the batch could land.
  STALE = "stale"

  property organization_id : Int64
  property repository_id : Int64
  property state : String = LandingBatch::TESTING
  property base_sha : String
  property tip_sha : String
  property ref : String
  property failure : String?
  property finished_at : Time?
  # Set while landing is on hold: that time does not count against the checks.
  property waits_from : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @repository_id : Int64, @base_sha : String, @tip_sha : String, @ref : String)
  end
end
