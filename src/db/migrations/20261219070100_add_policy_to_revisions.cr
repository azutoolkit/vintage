# What the policy asks of a revision. `repository_policy` is the repository's own `.vintage/policy.yml` as it
# was at the base commit; `requirements` is the evaluated result and `policy_digest` says which rules produced it.
class AddPolicyToRevisions < CQL::Migration(20261219070100_i64)
  def change
    change_table :revisions do
      add_column :repository_policy, String, null: true
      add_column :requirements, String, null: true
      add_column :policy_digest, String, null: true
    end
  end
end
