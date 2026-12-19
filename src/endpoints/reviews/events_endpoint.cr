module Vintage
  # A stream of "something changed" for one review (server-sent events). An event names the kind of change,
  # nothing more; the page then asks for itself again. Whoever may not read the review gets the usual 404.
  struct Reviews::EventsEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::EventStream)
    include Tenancy

    get "/:org/reviews/:number/events"

    def call : Azu::Response::EventStream
      user = viewer!
      organization = organization!
      review, _repository = review!(organization, access(organization, user))
      Live::Stream.to(Live.review_topic(review.id.not_nil!))
    end
  end
end
