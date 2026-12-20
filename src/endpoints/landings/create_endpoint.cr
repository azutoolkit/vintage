module Vintage
  # "Land": asks for the review to go onto the default branch, now or as soon as it has its approvals.
  # Needs write access to the repository, as merging does on GitHub.
  struct Landings::CreateEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/landing"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)

      if !access.write?(repository)
        Session.session.flash["error"] = "Landing needs write access to #{repository.full_name} on GitHub."
      elsif blocker = Landing::Queue.blocker(review, repository)
        Session.session.flash["error"] = blocker
      elsif held = Landing::Queue.held(organization, review, repository)
        Session.session.flash["error"] = held
      else
        Session.session.flash["notice"] = Landing::Queue.request(organization, review, repository, user.handle)
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
