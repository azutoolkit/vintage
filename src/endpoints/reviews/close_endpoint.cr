module Vintage
  # Ends a review without landing it. Its author may, and so may anyone who can write to the repository.
  struct Reviews::CloseEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/close"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)

      if refusal = Reviews::Close.refusal(review, user, access.write?(repository))
        Session.session.flash["error"] = refusal
      else
        Reviews::Close.run(review, user.handle.lchop('@'))
        Session.session.flash["notice"] = "#{review.label} is closed."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
