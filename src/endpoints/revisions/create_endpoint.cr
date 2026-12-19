module Vintage
  # Adds a revision to a review: the tip of its branch, or a commit named in the form.
  struct Revisions::CreateEndpoint
    include Azu::Endpoint(Revisions::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/revisions"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))

      begin
        result = Reviews::Submit.new.revise(review, Reviews::Author.user(user), create_request.head)
        redirect to: "/#{organization.slug}/reviews/#{review.number}?rev=#{result.revision.number}", status: 303
      rescue ex : Reviews::Refused
        Session.session.flash["error"] = ex.message || "That revision could not be added."
        redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
      end
    end
  end
end
