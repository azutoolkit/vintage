# Proof-carrying changes. A review may declare how its change proves itself (`proof_kind`: fix or refactor,
# `proof_tests`: the test files that show a fix, as JSON). Each revision of such a review gets one row in
# `proofs`: the commits Vintage built and CI ran, and what they showed.
class CreateProofs < CQL::Migration(20261220090000_i64)
  def change
    change_table :reviews do
      add_column :proof_kind, String, null: true
      add_column :proof_tests, String, null: true
    end
    create_table :proofs do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      references :revision, on_delete: :cascade
      references :repository, on_delete: :cascade
      text :kind
      text :tests
      text :without_sha, null: true
      text :with_sha, null: true
      text :state
      text :reason, null: true
      timestamp :finished_at, null: true
      timestamps
      index [:revision_id], unique: true, name: "uq_proofs_revision"
      index [:repository_id, :state], name: "idx_proofs_repository_state"
    end
  end
end
