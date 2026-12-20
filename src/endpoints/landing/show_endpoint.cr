module Vintage
  # One repository's landing queue: the default branch's latest commits, what is under test, who is in line.
  struct Landing::ShowEndpoint
    include Azu::Endpoint(Landing::ShowRequest, Landing::ShowPage)
    include Tenancy

    get "/:org/landing/:repo"

    def call : Landing::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: params["repo"].to_s, state: Repository::ACTIVE)
      not_found! unless repository && access.read?(repository)

      Landing::ShowPage.new(shell(user, organization, "landing", access), organization, repository,
        Landing::Board.commits(repository), Landing::Board.testing(repository), Landing::Board.queued(repository),
        Landing::Board.stopped([repository]), Landing::Feed.recent(repository, 20), organization_admin?(organization), access.write?(repository),
        show_request.live.empty? ? flash_messages : {} of String => String, Landing::Bisect.latest(repository),
        Repositories::Visibility.for(organization, user))
    end
  end
end
