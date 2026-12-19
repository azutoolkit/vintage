module Vintage
  # Opens a closed review again.
  struct Reviews::ReopenEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/reopen"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)

      if refusal = Reviews::Close.reopen_refusal(review, user, access.write?(repository))
        Session.session.flash["error"] = refusal
      else
        Reviews::Close.reopen(review)
        Session.session.flash["notice"] = "#{review.label} is open again."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
