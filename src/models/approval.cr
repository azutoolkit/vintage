require "cql"

# One person's approval of one revision of a review.
class Approval
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :approvals

  property review_id : Int64
  property revision_id : Int64
  property github_user_id : Int64
  property login : String
  property user_id : Int64?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@review_id : Int64, @revision_id : Int64, @github_user_id : Int64, @login : String, @user_id : Int64? = nil)
  end
end
