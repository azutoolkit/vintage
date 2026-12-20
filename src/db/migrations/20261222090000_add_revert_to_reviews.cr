# A review that Vintage opened to revert a landed commit: the commit it takes back out (`reverts_sha`) and the exact
# commit Vintage built for that (`revert_commit`). Only a revision whose head is that commit is judged as a revert,
# so commits pushed onto the branch afterwards are reviewed like any change.
class AddRevertToReviews < CQL::Migration(20261222090000_i64)
  def change
    change_table :reviews do
      add_column :reverts_sha, String, null: true
      add_column :revert_commit, String, null: true
    end
  end
end
