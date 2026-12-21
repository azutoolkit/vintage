# The model check: one reading of a revision against the repository's `INVARIANTS.md`, by the model the
# organization chose (`Vintage::Invariants`). Off for every repository until an owner switches it on.
class CreateInvariantChecks < CQL::Migration(20261228090000_i64)
  def change
    create_table :invariant_checks do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      text :state, default: "pending"
      text :reason, null: true
      text :summary, null: true
      text :findings, null: true
      text :provider, null: true
      text :model, null: true
      integer :files_sent, default: 0
      integer :files_left_out, default: 0
      integer :input_tokens, default: 0
      integer :output_tokens, default: 0
      timestamps
      index [:revision_id], unique: true, name: "uq_invariant_checks_revision"
    end
    change_table :repositories do
      add_column :model_check, Bool, null: false, default: false
    end
  end
end
