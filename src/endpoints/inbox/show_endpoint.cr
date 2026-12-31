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
      all = listing.open(filter)
      standing = Reviews::Standing.for(organization, all.compact_map(&.target))
      view = Inbox::Views.pick(show_request.show)
      sorted = Inbox::Views::Sorted.new(all, standing, user, access, organization)
      rows = sorted.of(view)
      visibility = Repositories::Visibility.for(organization, user)
      Inbox::ShowPage.new(Shell.data(user, csrf_tag, organization, "inbox", listing.open_count), organization, repositories,
        rows, listing.repositories, filter, standing, batch(rows, standing, user, access, visibility),
        show_request.live.empty? ? flash_messages : {} of String => String, view, sorted, visibility)
    end

    # The mechanical reviews the viewer could approve in one go, as `number:revision` pairs.
    private def batch(rows : Array(Reviews::Listing::Row), standing : Hash(Int64, Policy::Status), user : User,
                      access : Repositories::Access, visibility : Repositories::Visibility) : Array(String)
      rows.compact_map do |row|
        next unless target = row.target
        next unless status = standing[target.id.not_nil!]?
        next unless Reviews::Approve.batchable?(target, status) && !status.approved_by?(user.github_id)
        next if Reviews::Approve.refusal(row.review, row.repository, target, user, access.write?(row.repository), visibility)
        "#{row.review.number}:#{target.number}"
      end
    end
  end
end
