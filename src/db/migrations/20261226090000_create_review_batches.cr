# Reviewing in a batch. A person collects comments on a review without showing them to anyone (`draft_comments`),
# then sends them together (`Vintage::Threads::Batch`): each becomes a thread, and the batch (`review_batches`)
# is what an agent is handed in one piece (`agent_tasks.batch_id`). A deleted comment that had replies keeps its
# row without its text (`comments.deleted_by`).
class CreateReviewBatches < CQL::Migration(20261226090000_i64)
  def change
    create_table :draft_comments do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      references :user, on_delete: :cascade
      text :path, null: true
      text :side, default: "new"
      integer :line, null: true
      text :body
      timestamps
      index [:review_id, :user_id], name: "idx_draft_comments_review_user"
    end
    create_table :review_batches do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      text :author_name
      bigint :author_user_id, null: true
      boolean :to_agent, default: false
      text :summary, null: true
      integer :comments_count, default: 0
      timestamps
      index [:review_id], name: "idx_review_batches_review"
    end
    change_table :threads do
      add_column :batch_id, Int64, null: true
    end
    change_table :agent_tasks do
      add_column :batch_id, Int64, null: true
    end
    change_table :comments do
      add_column :deleted_by, String, null: true
    end
  end
end
