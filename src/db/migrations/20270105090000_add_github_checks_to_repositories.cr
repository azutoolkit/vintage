# The checks GitHub requires on the default branch (branch protection and rulesets), one name per line, as the last
# sync read them. Landing waits for them where an owner named none (`Repository#required_check_names`).
class AddGithubChecksToRepositories < CQL::Migration(20270105090000_i64)
  def change
    change_table :repositories do
      add_column :github_checks, String, null: false, default: ""
    end
  end
end
