# One person's approval of one revision. The person is identified as GitHub knows them, which is also how
# teams list their members.
class CreateApprovals < CQL::Migration(20261219070200_i64)
  def change
    create_table :approvals do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      bigint :github_user_id
      text :login
      bigint :user_id, null: true
      timestamps
      index [:revision_id, :github_user_id], unique: true, name: "uq_approvals_revision_person"
    end
  end
end
