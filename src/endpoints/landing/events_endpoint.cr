module Vintage
  # A stream of "a queue or a default branch changed" for the landing pages. Members only.
  struct Landing::EventsEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::EventStream)
    include Tenancy

    get "/:org/events/landing"

    def call : Azu::Response::EventStream
      viewer!
      organization = organization!
      Live::Stream.to(Live.landing_topic(organization.id.not_nil!))
    end
  end
end
