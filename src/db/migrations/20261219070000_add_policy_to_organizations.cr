# The organization's default policy, as the YAML its owners wrote on the settings page. Empty means the
# built-in default: one approval from a member with write access.
class AddPolicyToOrganizations < CQL::Migration(20261219070000_i64)
  def change
    change_table :organizations do
      add_column :policy, String, null: true
    end
  end
end
