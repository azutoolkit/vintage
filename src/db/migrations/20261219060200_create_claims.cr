# What the author says a change does, one statement per row, optionally pointing at a file and a line of the
# new code. The review page checks each one against the diff of the revision on screen.
class CreateClaims < CQL::Migration(20261219060200_i64)
  def change
    create_table :claims do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      integer :position
      text :body
      text :path, null: true
      integer :line, null: true
      timestamps
      index [:review_id, :position], name: "idx_claims_review_position"
    end
  end
end
