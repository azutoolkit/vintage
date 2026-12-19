module Vintage
  # The organizations the signed-in person belongs to. A member of exactly one goes straight to its inbox.
  struct Organizations::IndexEndpoint
    include Azu::Endpoint(Organizations::IndexRequest, Organizations::IndexPage)
    include Tenancy

    get "/orgs"

    def call : Organizations::IndexPage
      user = viewer!
      organizations = Organizations::Directory.for(user)
      shell = Shell.data(user, csrf_tag)

      if organizations.size == 1 && index_request.all != "1"
        status 303
        header "Location", "/#{organizations.first.slug}/inbox"
        return Organizations::IndexPage.new(shell, [] of Organizations::IndexPage::Entry, true, redirecting: true)
      end

      entries = organizations.map do |organization|
        id = organization.id.not_nil!
        Organizations::IndexPage::Entry.new(organization,
          Repository.where(organization_id: id, state: Repository::ACTIVE).count.to_i64,
          Membership.where(organization_id: id).count.to_i64)
      end
      Organizations::IndexPage.new(shell, entries, !user.github_id.nil?)
    end
  end
end
