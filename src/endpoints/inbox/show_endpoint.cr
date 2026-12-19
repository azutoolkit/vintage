module Vintage
  struct Inbox::ShowEndpoint
    include Azu::Endpoint(NoInput, Inbox::ShowPage)
    include Tenancy

    get "/:org/inbox"

    def call : Inbox::ShowPage
      user = viewer!
      organization = organization!
      repositories = Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE).count.to_i64
      Inbox::ShowPage.new(Shell.data(user, csrf_tag, organization, "inbox"), organization, repositories)
    end
  end
end
