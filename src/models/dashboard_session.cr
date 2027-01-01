require "cql"

# One person's look at this deployment through the remote dashboard. Written only by `Vintage::DashboardSessions`.
class DashboardSession
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :dashboard_sessions

  # Azu's id of the session, as its log lines have it. It opens nothing.
  property session_key : String
  # The names in `REMOTE_DASHBOARD_PEOPLE` and `REMOTE_DASHBOARD_APPROVERS`, and the fingerprints of their SSH keys. Where nobody
  # has to approve, a person is their own approver.
  property person : String
  property person_key : String
  property approver : String
  property approver_key : String
  property approval : String
  property reason : String
  property ticket : String?
  property client_address : String?
  # Empty while it lasts, and for good when the process was killed.
  property ended_at : Time?
  # Azu's word: expired, idle, revoked, replaced, stopped, ...
  property ended_because : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@session_key : String, @person : String, @person_key : String, @approver : String, @approver_key : String,
                 @approval : String, @reason : String, @ticket : String? = nil, @client_address : String? = nil)
  end
end
