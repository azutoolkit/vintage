require "cql"

# One attempt of one check on one commit, once CI finished it. A re-run is a row of its own.
class CheckRun
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :check_runs

  property repository_id : Int64
  # GitHub's id of the run, and of the suite (one workflow run) it belongs to.
  property github_id : Int64
  property suite_id : Int64?
  property sha : String
  # Empty when GitHub does not say: a pull request from a fork.
  property branch : String
  property name : String
  # GitHub's word: success, failure, cancelled, skipped, timed_out, ...
  property conclusion : String
  property started_at : Time
  property finished_at : Time
  property created_at : Time?
  property updated_at : Time?

  def initialize(@repository_id : Int64, @github_id : Int64, @sha : String, @branch : String, @name : String,
                 @conclusion : String, @started_at : Time, @finished_at : Time, @suite_id : Int64? = nil)
  end
end
