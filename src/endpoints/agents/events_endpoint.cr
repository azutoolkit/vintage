module Vintage
  # A stream of "an agent connected or changed" for Settings, Agents. Members only.
  struct Agents::EventsEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::EventStream)
    include Tenancy

    get "/:org/settings/agents/events"

    def call : Azu::Response::EventStream
      viewer!
      organization = organization!
      Live::Stream.to(Live.agents_topic(organization.id.not_nil!))
    end
  end
end
