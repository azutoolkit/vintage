# What a person was told: one row per person and event. `key` names the event (its kind and what it is
# about), so telling twice stores once. `github_user_id` 0 is the organization's channel, not a person.
class CreateNotifications < CQL::Migration(20261219195652_i64)
  def change
    create_table :notifications do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      bigint :github_user_id
      text :kind
      text :key
      text :line
      bigint :repository_id, null: true
      bigint :review_id, null: true
      timestamp :read_at, null: true
      timestamps
      index [:github_user_id, :key], unique: true, name: "uq_notifications_person_event"
      index [:organization_id, :github_user_id, :id], name: "idx_notifications_person"
      index [:review_id], name: "idx_notifications_review"
    end
  end
end
