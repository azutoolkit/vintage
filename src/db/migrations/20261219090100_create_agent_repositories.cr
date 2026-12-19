# The repositories an agent may use when it was not given all of them.
class CreateAgentRepositories < CQL::Migration(20261219090100_i64)
  def change
    create_table :agent_repositories do
      primary :id, Int64, auto_increment: true
      references :agent, on_delete: :cascade
      bigint :repository_id
      timestamps
      index [:agent_id, :repository_id], unique: true, name: "uq_agent_repositories"
    end
  end
end
