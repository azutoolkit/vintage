# What was changed through azu's remote dashboard in edit mode, who asked and who signed (`Vintage::DashboardSessions`).
class CreateDashboardChanges < CQL::Migration(20270105090100_i64)
  def change
    create_table :dashboard_changes do
      primary :id, Int64, auto_increment: true
      text :change_key
      text :session_key
      text :person
      text :kind
      text :what
      text :signed_by
      text :signed_key
      timestamp :finished_at, null: true
      boolean :succeeded, null: true
      text :error, null: true
      timestamps
      index [:change_key], unique: true, name: "uq_dashboard_changes_key"
      index [:session_key]
    end
  end
end
