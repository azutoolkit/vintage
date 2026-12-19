# What CI said about one commit: one row per check name, as reported by GitHub (check runs and statuses).
class CreateChecks < CQL::Migration(20261219100200_i64)
  def change
    create_table :checks do
      primary :id, Int64, auto_increment: true
      references :repository, on_delete: :cascade
      text :sha
      text :name
      text :state, default: "pending"
      text :summary, null: true
      timestamps
      index [:repository_id, :sha, :name], unique: true, name: "uq_checks_commit_name"
    end
  end
end
