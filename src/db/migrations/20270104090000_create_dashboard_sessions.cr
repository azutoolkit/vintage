# Who looked at this deployment through azu's remote dashboard, who approved it and why (`Vintage::DashboardSessions`).
class CreateDashboardSessions < CQL::Migration(20270104090000_i64)
  def change
    create_table :dashboard_sessions do
      primary :id, Int64, auto_increment: true
      text :session_key
      text :person
      text :person_key
      text :approver
      text :approver_key
      text :approval
      text :reason
      text :ticket, null: true
      text :client_address, null: true
      timestamp :ended_at, null: true
      text :ended_because, null: true
      timestamps
      index [:session_key], unique: true, name: "uq_dashboard_sessions_key"
    end
  end
end
