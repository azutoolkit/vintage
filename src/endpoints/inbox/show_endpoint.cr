module Vintage
  struct Inbox::ShowEndpoint
    include Azu::Endpoint(Inbox::ShowRequest, Inbox::ShowPage)
    include Tenancy

    get "/:org/inbox"

    def call : Inbox::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      listing = Reviews::Listing.new(organization, access)
      filter = show_request.repository.presence
      repositories = Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE).count.to_i64
      Inbox::ShowPage.new(Shell.data(user, csrf_tag, organization, "inbox", listing.open_count), organization, repositories,
        listing.open(filter), listing.repositories, filter)
    end
  end
end
