require "azu/joobq"

module Vintage
  # Posts one stored event to the organization's Slack channel (`Notify::Slack`).
  struct NotifySlackJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "notify"
    @retries = 3
    @max_retries = 3

    getter notification_id : Int64

    def initialize(@notification_id : Int64)
    end

    def perform
      Notify::Slack.deliver(notification_id)
    end
  end
end
