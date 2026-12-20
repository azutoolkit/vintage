# Automated bisect. When a default branch fails and CI did not run on every commit since the last one that
# passed, Vintage runs CI on those commits, halving the range each time, until one is left (`Vintage::Landing::Bisect`).
# A row is one such search: the commits still in range, oldest first and ending with a commit known to fail
# (`suspects`, JSON), the commit under test, and how it ended. A repository can turn it off (`bisect_enabled`).
class CreateBisections < CQL::Migration(20261225090000_i64)
  def change
    change_table :repositories do
      add_column :bisect_enabled, Bool, null: false, default: true
    end
    create_table :bisections do
      primary :id, Int64, auto_increment: true
      references :repository, on_delete: :cascade
      text :bad_sha
      text :suspects
      integer :candidates
      text :testing_sha, null: true
      integer :steps, default: 0
      text :state
      text :culprit_sha, null: true
      bigint :revert_review_id, null: true
      text :reason, null: true
      timestamp :finished_at, null: true
      timestamps
      index [:repository_id, :bad_sha], unique: true, name: "uq_bisections_repository_bad"
      index [:repository_id, :state], name: "idx_bisections_repository_state"
    end
  end
end
