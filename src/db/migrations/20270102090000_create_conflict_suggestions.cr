# What a model proposed for the conflicts between two commits (`Vintage::Conflicts::Suggest`). One row for each pair, so
# asking twice does not send the code twice, and a proposal is never shown for other commits than those it was made for.
class CreateConflictSuggestions < CQL::Migration(20270102090000_i64)
  def change
    create_table :conflict_suggestions do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      text :head_sha
      text :target_sha
      text :state, default: "pending"
      text :reason, null: true
      text :answers, sql_type: :text, default: "{}"
      text :provider, null: true
      text :model, null: true
      integer :input_tokens, default: 0
      integer :output_tokens, default: 0
      timestamps
      index [:review_id, :head_sha, :target_sha], unique: true, name: "uq_conflict_suggestions_commits"
    end
  end
end
