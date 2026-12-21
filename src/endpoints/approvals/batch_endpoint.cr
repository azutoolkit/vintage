module Vintage
  # Approves several mechanical reviews at once. Each one is checked as if it were approved alone, and only
  # when its change is all mechanical and it waits for nothing but an approval from someone with write access.
  struct Approvals::BatchEndpoint
    include Azu::Endpoint(Approvals::BatchRequest, Azu::Response::Empty)
    include Tenancy

    MAX = 100

    post "/:org/inbox/approvals"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)

      pairs = batch_request.reviews.split(',').first(MAX).compact_map do |pair|
        number, _, revision = pair.partition(':')
        number.to_i? && revision.to_i? ? {number.to_i, revision.to_i} : nil
      end
      approved = pairs.count { |number, revision| approve(organization, access, user, number, revision) }
      skipped = pairs.size - approved

      message = approved == 1 ? "Approved 1 review." : "Approved #{approved} reviews."
      message += " #{skipped} #{skipped == 1 ? "was" : "were"} left alone: changed since, or not yours to approve." if skipped > 0
      Session.session.flash[approved > 0 ? "notice" : "error"] = message
      redirect to: "/#{organization.slug}/inbox", status: 303
    end

    private def approve(organization : Organization, access : Repositories::Access, user : User, number : Int32, seen : Int32) : Bool
      review = Review.find_by(organization_id: organization.id.not_nil!, number: number)
      repository = review.try { |found| Repository.find?(found.repository_id) }
      return false unless review && repository && access.read?(repository)

      target = Reviews::Standing.target(Revision.where(review_id: review.id.not_nil!).order(number: :asc).all)
      return false unless target && target.number == seen
      return false if Reviews::Approve.refusal(review, repository, target, user, access.write?(repository),
                        Repositories::Visibility.for(organization, user))
      status = Reviews::Standing.of(organization, target)
      return false unless status && Reviews::Approve.batchable?(target, status) && !status.approved_by?(user.github_id)

      Reviews::Approve.give(review, target, user)
      true
    end
  end
end
