# Earned autonomy. An agent earns trust by landing proved changes; each row here is one time it lost that trust:
# a landed change of its was reverted (`revert`), the default branch went red on a commit it landed alone (`red`),
# or a person withdrew it (`withdrawn`). Trust is earned again from the newest strike on.
class CreateAgentStrikes < CQL::Migration(20261221090000_i64)
  def change
    create_table :agent_strikes do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      references :agent, on_delete: :cascade
      bigint :review_id, null: true
      text :kind
      text :sha, null: true
      text :by_login, null: true
      timestamps
      index [:agent_id, :created_at], name: "idx_agent_strikes_agent"
    end
  end
end
