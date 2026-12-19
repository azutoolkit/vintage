# When the Git mirror of a repository was last fetched, and why the last fetch failed (shown in settings).
class AddMirrorStateToRepositories < CQL::Migration(20261219050000_i64)
  def change
    change_table :repositories do
      add_column :fetched_at, Time, null: true
      add_column :fetch_error, String, null: true
    end
  end
end
