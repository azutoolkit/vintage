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
      Repositories::IndexPage.new(Shell.data(user, csrf_tag, organization, "settings"), organization, repositories,
        organization_admin?(organization), flash_messages)
    end
  end
end
