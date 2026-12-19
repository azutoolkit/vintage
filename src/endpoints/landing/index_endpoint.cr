module Vintage
  struct Landing::IndexEndpoint
    include Azu::Endpoint(NoInput, Landing::IndexPage)
    include Tenancy

    get "/:org/landing"

    def call : Landing::IndexPage
      user = viewer!
      organization = organization!
      repositories = Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE)
        .order(full_name: :asc).all
      Landing::IndexPage.new(shell(user, organization, "landing", access(organization, user)), repositories)
    end
  end
end
