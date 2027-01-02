# A batch waits for its checks from here on, when landing was on hold since it began (`Vintage::Landing::Orchestrator`).
class AddWaitsFromToLandingBatches < CQL::Migration(20270106090000_i64)
  def change
    change_table :landing_batches do
      add_column :waits_from, Time, null: true
    end
  end
end
