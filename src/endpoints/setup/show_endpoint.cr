module Vintage
  struct Setup::ShowEndpoint
    include Azu::Endpoint(NoInput, Setup::ShowPage)
    include Authentication

    get "/setup"

    def call : Setup::ShowPage
      Setup::ShowPage.new(Shell.data(current_user, csrf_tag), progress, flash_messages,
        Setup::Access.open?, Setup::Access.code_required?)
    end

    private def progress : Setup::ShowPage::Progress
      slug = GitHub::Credentials.current.try(&.slug)
      return Setup::ShowPage::Progress.new(nil, 0_i64, 0_i64, 0_i64, 0_i64) unless slug

      listed = Organization.where.not(state: Organization::REMOVED).all
      Setup::ShowPage::Progress.new(slug, listed.size.to_i64, listed.count { |organization| !organization.synced_at.nil? }.to_i64,
        Repository.where(state: Repository::ACTIVE).count.to_i64, Membership.count.to_i64)
    end
  end
end
