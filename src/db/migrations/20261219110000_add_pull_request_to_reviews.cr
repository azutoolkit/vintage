# The GitHub pull request a review is mirrored as, and how a review ended when it did not land.
# `origin` says where the review was opened: in Vintage, or on GitHub as a pull request.
class AddPullRequestToReviews < CQL::Migration(20261219110000_i64)
  def change
    change_table :reviews do
      add_column :origin, String, null: false, default: "vintage"
      add_column :pull_number, Int32, null: true
      add_column :pull_state, String, null: true
      add_column :pull_branch, String, null: true
      add_column :pull_digest, String, null: true
      add_column :pull_error, String, null: true
      add_column :closed_at, Time, null: true
      add_column :closed_by, String, null: true
    end
  end
end
