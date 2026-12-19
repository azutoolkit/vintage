require "cql"

# A person's GitHub identity on the user row: memberships are matched by `github_id`.
class AddGithubProfileToUsers < CQL::Migration(20261219040000_i64)
  def change
    change_table :users do
      add_column :github_id, Int64, null: true
      add_column :login, String, null: true
      add_column :name, String, null: true
      add_column :avatar_url, String, null: true
      add_index :github_id, unique: true
    end
  end
end
