# One changed file of a revision, with its parsed hunks, in the order Git lists them.
class CreateRevisionFiles < CQL::Migration(20261219050300_i64)
  def change
    create_table :revision_files do
      primary :id, Int64, auto_increment: true
      references :revision, on_delete: :cascade
      integer :position
      text :path, sql_type: :text
      text :old_path, sql_type: :text, null: true
      text :change
      integer :additions, default: 0
      integer :deletions, default: 0
      boolean :is_binary, default: false
      boolean :too_large, default: false
      json :hunks, null: true
      index [:revision_id, :position], name: "idx_revision_files_revision_position"
    end
  end
end
