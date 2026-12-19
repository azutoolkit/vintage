require "cql"

# A GitHub account (an organization, or one person's account) that installed the Vintage app.
class Organization
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :organizations

  ACTIVE    = "active"
  SUSPENDED = "suspended"
  REMOVED   = "removed"

  # First path segments the application answers itself: an organization with one of these logins gets
  # another slug, so its pages never collide with them.
  RESERVED = %w[account api assets auth dev-dashboard health login logout mcp orgs register setup spark webhooks]

  property github_id : Int64
  property login : String
  property slug : String
  property account_type : String = "Organization"
  property avatar_url : String?
  property installation_id : Int64?
  property state : String = Organization::ACTIVE
  property review_counter : Int32 = 0
  property synced_at : Time?
  # The default policy as YAML (see `Vintage::Policy::Document`); nil means the built-in default.
  property policy : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@github_id : Int64, @login : String, @slug : String, @account_type : String = "Organization")
  end

  def self.slug_for(login : String) : String
    slug = login.downcase
    RESERVED.includes?(slug) ? "#{slug}-org" : slug
  end

  def active? : Bool
    state == ACTIVE
  end

  def initial : String
    login[0, 1].upcase
  end
end
