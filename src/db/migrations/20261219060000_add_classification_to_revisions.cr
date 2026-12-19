# What the classifier found in a revision: its highest risk, the tags of its hunks (comma separated), one line
# that says why (shown in the inbox), how many hunks carry the highest risk, and the classifier version that
# wrote them. A revision classified by an older version is classified again when it is next read.
class AddClassificationToRevisions < CQL::Migration(20261219060000_i64)
  def change
    change_table :revisions do
      add_column :risk, String, null: true
      add_column :tags, String, null: true
      add_column :note, String, null: true
      add_column :risky_hunks, Int32, default: 0
      add_column :classified, Int32, default: 0
    end
  end
end
