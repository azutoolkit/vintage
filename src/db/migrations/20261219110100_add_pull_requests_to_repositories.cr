# Whether a repository's reviews are mirrored as GitHub pull requests, and pull requests opened on GitHub
# become reviews. Off until an owner turns it on: it writes to GitHub.
class AddPullRequestsToRepositories < CQL::Migration(20261219110100_i64)
  def change
    change_table :repositories do
      add_column :pull_requests, Bool, null: false, default: false
    end
  end
end
