module Vintage
  # Approves the revision the person read. Needs write access to the repository, as on GitHub.
  struct Approvals::CreateEndpoint
    include Azu::Endpoint(Approvals::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/approvals"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
      target = Reviews::Standing.target(revisions)

      refusal = Reviews::Approve.refusal(review, repository, target, user, access.write?(repository),
        Repositories::Visibility.for(organization, user))
      if target && refusal.nil? && create_request.revision.to_i? != target.number
        refusal = "#{target.label} arrived since you opened the page. Read it, then approve."
      end

      if target && refusal.nil? && Reviews::Approve.flagged?(review, target) && create_request.acknowledged != Reviews::Approve::ACKNOWLEDGED
        refusal = Reviews::Approve::UNREAD
      end

      if target && refusal.nil?
        Reviews::Approve.give(review, target, user)
        Session.session.flash["notice"] = "You approved #{target.label}."
      else
        Session.session.flash["error"] = refusal || "This review cannot be approved yet."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    end
  end
end
