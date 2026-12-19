# One review on its way to the default branch. `merge_sha` is its commit in the batch under test; it becomes
# `landed_sha` when the default branch moves there.
class CreateLandings < CQL::Migration(20261219100100_i64)
  def change
    create_table :landings do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      bigint :repository_id
      references :review, on_delete: :cascade
      bigint :revision_id
      bigint :batch_id, null: true
      text :state, default: "queued"
      text :requested_by
      boolean :solo, default: false
      text :merge_sha, null: true
      text :landed_sha, null: true
      text :failure, null: true
      timestamp :finished_at, null: true
      timestamps
      index [:repository_id, :state], name: "idx_landings_repository_state"
      index [:review_id], name: "idx_landings_review"
    end
  end
end
