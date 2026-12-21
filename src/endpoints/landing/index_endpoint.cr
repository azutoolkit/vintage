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
        Landing::Board.summaries(repositories), Landing::Board.stopped(repositories), ready(organization, access),
        Repositories::Visibility.for(organization, user))
    end

    # Open reviews that have every approval they need and that nobody has asked to land yet: what waits on a person.
    private def ready(organization : Organization, access : Repositories::Access) : Array(Reviews::Listing::Row)
      rows = Reviews::Listing.new(organization, access).open.select do |row|
        row.repository.landing_enabled && !row.repository.archived && row.review.land_requested_at.nil? && row.target
      end
      standing = Reviews::Standing.for(organization, rows.compact_map(&.target))
      rows.select { |row| standing[row.target.not_nil!.id.not_nil!]?.try(&.satisfied?) }
    end
  end
end
