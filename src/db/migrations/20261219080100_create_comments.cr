# One message in a thread, written by a person or by an agent. `instruction` marks a message that asked the
# review's agent to change something.
class CreateComments < CQL::Migration(20261219080100_i64)
  def change
    create_table :comments do
      primary :id, Int64, auto_increment: true
      references :thread, on_delete: :cascade
      bigint :review_id
      text :author_kind, default: "user"
      text :author_name
      bigint :author_user_id, null: true
      bigint :agent_id, null: true
      text :body
      boolean :instruction, default: false
      timestamps
      index [:thread_id, :id], name: "idx_comments_thread"
    end
  end
end
