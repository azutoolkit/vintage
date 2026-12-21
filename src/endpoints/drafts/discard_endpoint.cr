module Vintage
  # Throws away a comment its author has not sent.
  struct Drafts::DiscardEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include DraftLookup

    post "/:org/reviews/:number/drafts/:draft/discard"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))
      draft = draft!(review, user)
      back = draft_back(organization, review, draft)
      Threads::Drafts.discard(draft)
      redirect to: back, status: 303
    end
  end
end
