require "cql"

# What one person was told about one event. Written only by `Vintage::Notify`.
class Notification
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :notifications

  # Not a person: the row that says the organization's channel was told.
  CHANNEL = 0_i64

  property organization_id : Int64
  property github_user_id : Int64
  property kind : String
  # The event: its kind and what it is about. One row per person and key.
  property key : String
  property line : String
  property repository_id : Int64?
  property review_id : Int64?
  property read_at : Time?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@organization_id : Int64, @github_user_id : Int64, @kind : String, @key : String, @line : String)
  end

  def unread? : Bool
    read_at.nil?
  end
end
