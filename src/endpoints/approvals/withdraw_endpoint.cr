module Vintage
  # Takes back the person's own approval of a revision.
  struct Approvals::WithdrawEndpoint
    include Azu::Endpoint(Approvals::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/approvals/withdraw"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))
      revision = create_request.revision.to_i?.try { |number| Revision.find_by(review_id: review.id.not_nil!, number: number) }

      if revision && review.open? && Reviews::Approve.withdraw(review, revision, user)
        Session.session.flash["notice"] = "Your approval of #{revision.label} was withdrawn."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
