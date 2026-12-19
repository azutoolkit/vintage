module Vintage
  # A stream of "something changed" for an organization's reviews, for the inbox. Members only.
  struct Inbox::EventsEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::EventStream)
    include Tenancy

    get "/:org/inbox/events"

    def call : Azu::Response::EventStream
      viewer!
      organization = organization!
      Live::Stream.to(Live.inbox_topic(organization.id.not_nil!))
    end
  end
end
