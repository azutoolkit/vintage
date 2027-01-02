require "cql"

# One change that a person signed in the remote dashboard's edit mode. Written only by `Vintage::DashboardSessions`, before it is made.
class DashboardChange
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :dashboard_changes

  # Azu's id of the change, as its log lines have it.
  property change_key : String
  # The visit it was asked in (`DashboardSession#session_key`).
  property session_key : String
  property person : String
  # tasks or flags
  property kind : String
  # The task with its arguments, or the flag and what it became.
  property what : String
  # Who signed it: the person, or an approver where the app has some.
  property signed_by : String
  property signed_key : String
  # Empty while it is made, and for good when the process ended in the middle of it.
  property finished_at : Time?
  property succeeded : Bool?
  # The class of the error, or azu's word for why it was not made.
  property error : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@change_key : String, @session_key : String, @person : String, @kind : String, @what : String, @signed_by : String,
                 @signed_key : String)
  end
end
