require "cql"

# One review on its way to its repository's default branch (table `landings`).
class LandingEntry
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :landings

  QUEUED    = "queued"
  TESTING   = "testing"
  LANDED    = "landed"
  CONFLICT  = "conflict"
  FAILED    = "failed"
  CANCELLED = "cancelled"

  LIVE = [QUEUED, TESTING]

  property organization_id : Int64
  property repository_id : Int64
  property review_id : Int64
  property revision_id : Int64
  property batch_id : Int64?
  property state : String = LandingEntry::QUEUED
  property requested_by : String
  # Tested on its own because a batch it was part of failed.
  property solo : Bool = false
  property merge_sha : String?
  property landed_sha : String?
  property failure : String?
  property finished_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @repository_id : Int64, @review_id : Int64, @revision_id : Int64,
                 @requested_by : String)
  end

  def live? : Bool
    state.in?(LIVE)
  end
end
