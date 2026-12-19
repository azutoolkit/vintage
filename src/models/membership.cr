require "cql"

class Membership
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :memberships

  ADMIN  = "admin"
  MEMBER = "member"

  property organization_id : Int64
  property github_user_id : Int64
  property login : String
  property avatar_url : String?
  property role : String = Membership::MEMBER
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @github_user_id : Int64, @login : String, @role : String = MEMBER)
  end

  def admin? : Bool
    role == ADMIN
  end
end
