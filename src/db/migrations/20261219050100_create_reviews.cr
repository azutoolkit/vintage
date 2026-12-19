# One proposed change to one repository. `number` comes from the organization's counter and is shown
# as V-<number>. The diff itself lives in `revisions`: a review gets a new one each time its branch moves.
class CreateReviews < CQL::Migration(20261219050100_i64)
  def change
    create_table :reviews do
      primary :id, Int64, auto_increment: true
      references :organization, on_delete: :cascade
      references :repository, on_delete: :cascade
      integer :number
      text :title
      text :intent, sql_type: :text, default: ""
      text :why, sql_type: :text, default: ""
      text :author_kind, default: "user"
      text :author_name
      bigint :author_user_id, null: true
      bigint :agent_id, null: true
      text :source_ref, null: true
      text :base_ref
      bigint :parent_review_id, null: true
      text :status, default: "open"
      integer :revision_count, default: 0
      timestamps
      index [:organization_id, :number], unique: true, name: "uq_reviews_org_number"
      index [:organization_id, :status], name: "idx_reviews_org_status"
      index [:repository_id, :source_ref], name: "idx_reviews_repository_source"
    end
  end
end
