module Vintage
  struct Notifications::SlackRequest
    include Azu::Request

    # An incoming-webhook address of Slack. `Notify::Slack.valid?` decides; this only bounds its size.
    getter address : String = ""

    validate address, size: 1..500
  end
end
