require "cql"

# Every verified GitHub delivery, once: `delivery_id` is GitHub's X-GitHub-Delivery.
class CreateWebhookDeliveries < CQL::Migration(20261219040600_i64)
  def change
    create_table :webhook_deliveries do
      primary :id, Int64, auto_increment: true
      text :delivery_id, unique: true
      text :event
      text :action, null: true
      bigint :installation_id, null: true
      text :payload, sql_type: :text
      text :state, default: "received"
      text :error, null: true
      timestamp :processed_at, null: true
      timestamps
    end
  end
end
