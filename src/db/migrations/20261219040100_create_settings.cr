require "cql"

# Instance-wide settings. A sealed value is ciphertext from Vintage::Secrets, bound to its key.
class CreateSettings < CQL::Migration(20261219040100_i64)
  def change
    create_table :settings do
      primary :id, Int64, auto_increment: true
      text :key, unique: true
      text :value, sql_type: :text
      boolean :sealed, default: false
      timestamps
    end
  end
end
