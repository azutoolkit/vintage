# One version of a review's change: the commit it ends at and the commit it is compared with (the merge base
# with the target branch). A background job reads the diff from the Git mirror; `state` says how far it got.
class CreateRevisions < CQL::Migration(20261219050200_i64)
  def change
    create_table :revisions do
      primary :id, Int64, auto_increment: true
      references :review, on_delete: :cascade
      integer :number
      text :requested_ref
      text :head_sha, null: true
      text :base_sha, null: true
      text :author_name
      text :state, default: "pending"
      text :error, null: true
      integer :files_count, default: 0
      integer :additions, default: 0
      integer :deletions, default: 0
      boolean :truncated, default: false
      timestamps
      index [:review_id, :number], unique: true, name: "uq_revisions_review_number"
    end
  end
end
