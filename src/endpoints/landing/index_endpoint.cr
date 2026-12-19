module Vintage
  # Every repository's way to its default branch: health, what is in line, what stopped.
  struct Landing::IndexEndpoint
    include Azu::Endpoint(NoInput, Landing::IndexPage)
    include Tenancy

    get "/:org/landing"

    def call : Landing::IndexPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repositories = access.readable(Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE)
        .order(full_name: :asc).all)
      Landing::IndexPage.new(shell(user, organization, "landing", access), organization,
        Landing::Board.summaries(repositories), Landing::Board.stopped(repositories))
    end
  end
end
