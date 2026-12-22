# What a person decided about each conflict of a review (`Vintage::Conflicts::Draft`), and the merge commit it became
# (`Vintage::Conflicts::Commit`). `commit_sha` is empty while it is a draft: one per person and review.
class CreateConflictResolutions < CQL::Migration(20270101090000_i64)
  def change
    create_table :conflict_resolutions do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :user, on_delete: :cascade
      text :name
      text :answers, sql_type: :text, default: "{}"
      boolean :typed, default: false
      text :commit_sha, default: ""
      timestamps
      index [:review_id, :user_id, :commit_sha], unique: true, name: "uq_conflict_resolutions_draft"
    end
  end
end
