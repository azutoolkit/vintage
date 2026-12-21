# What the review said (title, intent, why) when the model read the revision, as a digest: when the review says
# something else afterwards, the revision is read again (`Vintage::Invariants.redescribed`).
class AddDescribedToInvariantChecks < CQL::Migration(20261229090000_i64)
  def change
    change_table :invariant_checks do
      add_column :described, String, null: true
    end
  end
end
