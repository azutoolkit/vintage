# One speculative merge under test: the queued changes it carries, applied in order on top of `base_sha`.
# `tip_sha` is pushed to `ref` so CI runs on exactly the commit that would become the default branch.
class CreateLandingBatches < CQL::Migration(20261219100000_i64)
  def change
    create_table :landing_batches do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      references :repository, on_delete: :cascade
      text :state, default: "testing"
      text :base_sha
      text :tip_sha
      text :ref
      text :failure, null: true
      timestamp :finished_at, null: true
      timestamps
      index [:repository_id, :state], name: "idx_landing_batches_repository_state"
    end
  end
end
