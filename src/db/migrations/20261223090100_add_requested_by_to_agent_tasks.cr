# Who asked for an agent's task: a person's login, or `policy:<rule>` when a policy rule asked a reviewer agent to
# review (`Vintage::Agents::Reviewers`). Older tasks have none.
class AddRequestedByToAgentTasks < CQL::Migration(20261223090100_i64)
  def change
    change_table :agent_tasks do
      add_column :requested_by, String, null: true
    end
  end
end
