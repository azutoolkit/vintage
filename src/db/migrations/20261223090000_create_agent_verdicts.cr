# What a reviewer agent said about one revision of someone else's review: `approve`, `changes` or `comment`, with a
# summary. A verdict belongs to one revision, as an approval does: a new revision needs a new one. Whether an
# `approve` counts for the policy is decided when it is read (`Vintage::Agents::Reviewers.counts?`).
class CreateAgentVerdicts < CQL::Migration(20261223090000_i64)
  def change
    create_table :agent_verdicts do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      references :agent, on_delete: :cascade
      bigint :task_id, null: true
      text :verdict
      text :summary
      timestamps
      index [:revision_id, :agent_id], unique: true, name: "uq_agent_verdicts_revision_agent"
    end
  end
end
