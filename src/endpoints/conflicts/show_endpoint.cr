module Vintage
  # What stands between a review and its target branch: each conflict with both sides and where the target
  # branch's side came from.
  struct Conflicts::ShowEndpoint
    include Azu::Endpoint(NoInput, Conflicts::ShowPage)
    include Tenancy

    get "/:org/reviews/:number/conflicts"

    def call : Conflicts::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      visibility = Repositories::Visibility.for(organization, user)
      Conflicts::ShowPage.new(shell(user, organization, "inbox", access), organization, review, repository,
        Conflicts::Reading.new(review, repository, visibility), visibility)
    end
  end
end
