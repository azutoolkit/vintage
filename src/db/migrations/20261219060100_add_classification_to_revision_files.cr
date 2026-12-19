# The classifier's result per file: its highest risk and the tags of its hunks (comma separated). The tags of
# each hunk are kept with the hunk, in `hunks`.
class AddClassificationToRevisionFiles < CQL::Migration(20261219060100_i64)
  def change
    change_table :revision_files do
      add_column :risk, String, null: true
      add_column :tags, String, null: true
    end
  end
end
