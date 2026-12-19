require "cql"

# Migration to create users table
# Generated at 2026-12-19 01:18:59 UTC
class CreateUsers < CQL::Migration(20261219011859_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :users do
      primary :id, Int64, auto_increment: true
      text :email, unique: true
      text :password_digest
      timestamps
    end
  end
end
