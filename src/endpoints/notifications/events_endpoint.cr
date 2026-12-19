module Vintage
  # A stream of "you were told something" for one person in one organization. Members only.
  struct Notifications::EventsEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::EventStream)
    include Tenancy

    get "/:org/for-you/events"

    def call : Azu::Response::EventStream
      user = viewer!
      organization = organization!
      Live::Stream.to(Live.person_topic(organization.id.not_nil!, user.github_id || Notification::CHANNEL))
    end
  end
end
