module Vintage
  struct Repositories::IndexEndpoint
    include Azu::Endpoint(NoInput, Repositories::IndexPage)
    include Tenancy

    get "/:org/settings/repositories"

    def call : Repositories::IndexPage
      user = viewer!
      organization = organization!
      repositories = Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE)
        .order(full_name: :asc).all
      Repositories::IndexPage.new(shell(user, organization, "settings", access(organization, user)), organization, repositories,
        organization_admin?(organization), flash_messages)
    end
  end
end
