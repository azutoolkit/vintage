# Stands in for Slack: no spec sends anything off this machine. Records what would have been posted and
# answers `status`.
module SlackRecorder
  class_property status : Int32 = 200
  class_getter posts = [] of {String, String}

  def self.reset : Nil
    @@status = 200
    posts.clear
    Vintage::Notify::Slack.transport = ->(address : String, body : String) {
      posts << {address, body}
      status
    }
  end

  # The texts posted, in order.
  def self.texts : Array(String)
    posts.map { |_address, body| JSON.parse(body)["text"].as_s }
  end
end

Spec.before_each { SlackRecorder.reset }
