require "cql"

# An agent task is watched while an agent holds it (`Vintage::Agents::Quiet`, run `agent-task` on azu/runs):
# `run_id` names the watch of its current claim, `releases` counts how often it was taken back from an agent that
# went quiet (once puts it back in the queue; a second silence fails it).
class AddRunToAgentTasks < CQL::Migration(20261226090001_i64)
  def change
    change_table :agent_tasks do
      add_column :run_id, String, null: true
      add_column :releases, Int32, default: 0
    end
  end
end
