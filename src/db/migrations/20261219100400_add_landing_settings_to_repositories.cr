# How a repository's changes are tested before they land: wait for CI on the speculative commit (`checks`)
# or land without waiting (`none`), and which checks must pass (one name per line; empty means every check
# that reports).
class AddLandingSettingsToRepositories < CQL::Migration(20261219100400_i64)
  def change
    change_table :repositories do
      add_column :ci_mode, String, null: false, default: "checks"
      add_column :required_checks, String, null: false, default: ""
    end
  end
end
