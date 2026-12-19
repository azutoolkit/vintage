require "cql"

# A coding agent connected to one organization. See `Vintage::Agents::Registry` for how one is made and
# `Vintage::Agents::Token` for its credential.
class Agent
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :agents

  ACTIVE  = "active"
  REVOKED = "revoked"

  # An agent that called within this long is shown as online. A waiting agent calls at least twice a minute.
  ONLINE_FOR = 2.minutes

  property organization_id : Int64
  property name : String
  # The person who answers for this agent. Their approval does not count for a team on its reviews.
  property supervisor_github_id : Int64
  property supervisor_login : String
  property all_repositories : Bool = true
  property token_digest : String
  # The last characters of the token, to tell one from another. Never enough to use it.
  property token_hint : String
  property state : String = Agent::ACTIVE
  # What the agent said it is when it connected ("claude-code 2.1").
  property client : String?
  property created_by : String
  property last_seen_at : Time?
  property revoked_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @name : String, @supervisor_github_id : Int64, @supervisor_login : String,
                 @token_digest : String, @token_hint : String, @created_by : String)
  end

  def active? : Bool
    state == ACTIVE
  end

  def online?(now : Time = Time.utc) : Bool
    active? && (last_seen_at.try { |seen| now - seen < ONLINE_FOR } || false)
  end
end
