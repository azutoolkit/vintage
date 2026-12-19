require "cql"

class WebhookDelivery
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :webhook_deliveries

  RECEIVED  = "received"
  PROCESSED = "processed"
  IGNORED   = "ignored"
  FAILED    = "failed"

  property delivery_id : String
  property event : String
  property action : String?
  property installation_id : Int64?
  property payload : String
  property state : String = WebhookDelivery::RECEIVED
  property error : String?
  property processed_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@delivery_id : String, @event : String, @payload : String, @action : String? = nil,
                 @installation_id : Int64? = nil)
  end
end
