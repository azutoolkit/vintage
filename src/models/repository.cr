require "cql"

class Repository
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :repositories

  ACTIVE  = "active"
  REMOVED = "removed"

  CHECKS = "checks"
  NONE   = "none"

  property organization_id : Int64
  property github_id : Int64
  property name : String
  property full_name : String
  property default_branch : String = "main"
  property visibility : String = "private"
  property archived : Bool = false
  property landing_enabled : Bool = false
  # `checks`: a change lands when CI passes on the commit it would become. `none`: it lands without waiting.
  property ci_mode : String = Repository::CHECKS
  # The checks that must pass, one name per line. Empty: every check that reports.
  property required_checks : String = ""
  # When the default branch fails and CI did not say with which commit, Vintage asks CI about the commits in
  # between and opens the revert of the one it finds (`Vintage::Landing::Bisect`).
  property bisect_enabled : Bool = true
  # Reviews are mirrored as GitHub pull requests, and pull requests opened on GitHub become reviews.
  property pull_requests : Bool = false
  # New revisions are read by a model against `INVARIANTS.md` (`Vintage::Invariants`). The diff leaves Vintage
  # for the provider the organization chose, so an owner switches it on.
  property model_check : Bool = false
  property state : String = Repository::ACTIVE
  property fetched_at : Time?
  property fetch_error : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @github_id : Int64, @name : String, @full_name : String)
  end

  def waits_for_checks? : Bool
    ci_mode != NONE
  end

  def required_check_names : Array(String)
    required_checks.lines.map(&.strip).reject(&.empty?)
  end

  def private? : Bool
    visibility != "public"
  end
end
