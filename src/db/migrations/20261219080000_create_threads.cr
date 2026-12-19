# A conversation on a review: about one line of the change, or about the change as a whole (no path).
# `revision_id`, `path` and `line` say where the thread is now; they move when a new revision arrives
# (`Vintage::Threads::Reanchor`). The `origin_*` columns keep where it was written.
class CreateThreads < CQL::Migration(20261219080000_i64)
  def change
    create_table :threads do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      references :review, on_delete: :cascade
      bigint :revision_id
      bigint :origin_revision_id
      text :path, null: true
      text :origin_path, null: true
      text :side, default: "new"
      integer :line, null: true
      integer :origin_line, null: true
      text :snippet, null: true
      boolean :outdated, default: false
      text :state, default: "open"
      text :author_kind, default: "user"
      text :author_name
      bigint :author_user_id, null: true
      bigint :agent_id, null: true
      text :resolved_by, null: true
      integer :comments_count, default: 0
      timestamps
      index [:review_id, :state], name: "idx_threads_review_state"
    end
  end
end
