module Vintage
  # The form a person opens a review with. Agents submit through the API instead; both end in `Reviews::Submit`.
  struct Reviews::NewEndpoint
    include Azu::Endpoint(Reviews::NewRequest, Reviews::NewPage)
    include Tenancy

    get "/:org/reviews/new"

    def call : Reviews::NewPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repositories = access.readable(Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE,
        archived: false).order(name: :asc).all)
      Reviews::NewPage.new(shell(user, organization, "inbox", access), organization, repositories, new_request, flash_messages)
    end
  end
end
