module Vintage
  # Takes a review out of the landing queue. Needs write access to the repository.
  struct Landings::CancelEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/landing/cancel"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)

      if !access.write?(repository)
        Session.session.flash["error"] = "Changing the queue needs write access to #{repository.full_name} on GitHub."
      elsif review.open? && review.land_requested_at
        Landing::Queue.cancel(review, repository, user.handle)
        Session.session.flash["notice"] = "#{review.label} was taken out of the landing queue."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
