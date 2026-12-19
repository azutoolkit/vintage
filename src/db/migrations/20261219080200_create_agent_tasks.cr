# Work a person asked an agent to do: one row per instruction in a thread. `round` counts the instructions of
# one thread; an agent gets three (`Vintage::Agents::Tasks::MAX_ROUNDS`), then a person takes over.
class CreateAgentTasks < CQL::Migration(20261219080200_i64)
  def change
    create_table :agent_tasks do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      references :review, on_delete: :cascade
      bigint :thread_id, null: true
      bigint :comment_id, null: true
      bigint :agent_id
      text :kind, default: "instruction"
      integer :round, default: 1
      text :state, default: "queued"
      text :instruction
      text :progress, null: true
      text :failure, null: true
      bigint :result_revision_id, null: true
      timestamp :claimed_at, null: true
      timestamp :finished_at, null: true
      timestamps
      index [:agent_id, :state], name: "idx_agent_tasks_agent_state"
      index [:thread_id], name: "idx_agent_tasks_thread"
    end
  end
end
