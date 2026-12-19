# The landing feed of a repository: one line per thing that happened, newest shown first.
class CreateLandingEvents < CQL::Migration(20261219100300_i64)
  def change
    create_table :landing_events do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      references :repository, on_delete: :cascade
      bigint :review_id, null: true
      text :kind
      text :line
      timestamps
      index [:repository_id, :id], name: "idx_landing_events_repository"
    end
  end
end
