module Vintage
  # Tells open pages that something changed. A message names the kind of thing (`thread`, `approval`,
  # `revision`, `task`, `review`), never its content: a page that hears one asks the server again, and that
  # request is checked like any other. Web processes and the worker share the topics through Redis.
  module Live
    def self.review_topic(review_id : Int64) : String
      "review:#{review_id}"
    end

    def self.inbox_topic(organization_id : Int64) : String
      "org:#{organization_id}:inbox"
    end

    # Something about `review` changed: its own page and its organization's inbox hear it, and so does its
    # pull request on GitHub where the repository mirrors reviews.
    def self.review(review : Review, kind : String) : Nil
      publish(review_topic(review.id.not_nil!), kind)
      publish(inbox_topic(review.organization_id), kind)
      PullRequests.touch(review, kind)
    end

    def self.person_topic(organization_id : Int64, github_user_id : Int64) : String
      "org:#{organization_id}:person:#{github_user_id}"
    end

    # What one person has been told changed (`Notify`): their "For you" count hears it.
    def self.person(organization_id : Int64, github_user_id : Int64) : Nil
      publish(person_topic(organization_id, github_user_id), "notification")
    end

    def self.landing_topic(organization_id : Int64) : String
      "org:#{organization_id}:landing"
    end

    # A queue, a batch or the health of a default branch changed: the landing pages hear it.
    def self.landing(repository : Repository) : Nil
      publish(landing_topic(repository.organization_id), "landing")
    end

    def self.agent_topic(agent_id : Int64) : String
      "agent:#{agent_id}:work"
    end

    def self.agents_topic(organization_id : Int64) : String
      "org:#{organization_id}:agents"
    end

    # There is work for the agent: a call of its that is waiting for some wakes up.
    def self.work(agent_id : Int64) : Nil
      publish(agent_topic(agent_id), "task")
    end

    # An agent of the organization connected, or was changed: the agents page hears it.
    def self.agents(organization_id : Int64) : Nil
      publish(agents_topic(organization_id), "agent")
    end

    # A page that cannot be told is a page that is a little stale, not a failed request.
    private def self.publish(topic : String, kind : String) : Nil
      Azu::PubSub.broadcast(topic, kind)
    rescue ex
      Log.warn { "Live update not sent to #{topic}: #{ex.message}" }
    end
  end
end

module Vintage
  # The server-sent event stream of one topic.
  module Live::Stream
    def self.to(topic : String) : Azu::Response::EventStream
      changes = ::Channel(String).new(16)
      subscription = Azu::PubSub.subscribe(topic) do |message|
        # A reader that is not keeping up loses nothing by missing one: the next event makes it look again.
        select
        when changes.send(message.payload)
        else
        end
      end
      Azu::Response::EventStream.new(retry: 3.seconds) do |events|
        events.forward(changes) { |kind| Azu::Response::EventStream::Event.new(kind, event: "changed") }
      end.on_close do
        subscription.cancel
        changes.close
      end
    end
  end
end
