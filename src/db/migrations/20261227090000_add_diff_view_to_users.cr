# How a person reads diffs: `unified` (one column) or `split` (old beside new). Chosen on a review page and kept.
class AddDiffViewToUsers < CQL::Migration(20261227090000_i64)
  def change
    change_table :users do
      add_column :diff_view, String, null: false, default: "unified"
    end
  end
end
