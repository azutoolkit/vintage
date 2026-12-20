# What `Vintage::Intent` found the change does beyond what its review says (JSON), and the rules' version that found
# it. 0 means not checked yet, or the review's words or the revision's tags have changed since.
class AddIntentFindingsToRevisions < CQL::Migration(20261224090000_i64)
  def change
    change_table :revisions do
      add_column :intent_findings, String, null: true
      add_column :intent_checked, Int32, null: false, default: 0
    end
  end
end
