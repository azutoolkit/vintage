# Whether an open review still merges into the branch it is for, as last checked (`Vintage::Conflicts::Detect`):
# one row per review, replaced when either side moves.
class CreateReviewConflicts < CQL::Migration(20261230090000_i64)
  def change
    create_table :review_conflicts do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      text :target_sha
      text :state, default: "clean"
      text :paths, default: "[]"
      timestamps
      index [:review_id], unique: true, name: "uq_review_conflicts_review"
    end
  end
end
