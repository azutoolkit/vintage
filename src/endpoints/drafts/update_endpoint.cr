module Vintage
  # Rewrites a comment its author has not sent yet.
  struct Drafts::UpdateEndpoint
    include Azu::Endpoint(Drafts::UpdateRequest, Azu::Response::Empty)
    include Tenancy
    include DraftLookup

    post "/:org/reviews/:number/drafts/:draft"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))
      draft = draft!(review, user)
      begin
        Threads::Drafts.edit(draft, update_request.body)
      rescue ex : Threads::Refused
        Session.session.flash["error"] = ex.message || "The comment was not changed."
      end
      redirect to: "#{draft_back(organization, review, draft)}#draft-#{draft.id}", status: 303
    end
  end
end
