module Vintage
  # Reads a revision again after its first reading failed (the branch was not pushed yet, GitHub did not answer).
  struct Revisions::RetryEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/revisions/:revision/retry"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))
      revision = params["revision"].to_s.to_i?.try { |number| Revision.find_by(review_id: review.id.not_nil!, number: number) }
      not_found! unless revision

      if revision.failed?
        revision.update!(state: Revision::PENDING, error: nil, updated_at: Time.utc)
        Background.derive_revision(revision.id.not_nil!)
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}?rev=#{revision.number}", status: 303
    end
  end
end
