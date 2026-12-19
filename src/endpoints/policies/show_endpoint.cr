module Vintage
  # The organization's default policy: its rules in words, the YAML behind them, and a try-out on a review.
  # Every member can read it; owners change it.
  struct Policies::ShowEndpoint
    include Azu::Endpoint(Policies::ShowRequest, Policies::ShowPage)
    include Tenancy

    get "/:org/settings/policy"

    def call : Policies::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      admin = organization_admin?(organization)
      rows = Reviews::Listing.new(organization, access).open
      Policies::ShowPage.new(shell(user, organization, "settings", access), organization, admin,
        admin ? Policy::Draft.get(organization, user) : nil, rows, trial(organization, rows), flash_messages)
    end

    # The review picked under "Try it on a review" and where it stands, when the viewer can read it.
    private def trial(organization : Organization, rows : Array(Reviews::Listing::Row)) : {Reviews::Listing::Row, Policy::Status}?
      return unless number = show_request.review.to_i?
      return unless row = rows.find { |candidate| candidate.review.number == number }
      return unless target = row.rated
      Reviews::Standing.of(organization, target).try { |status| {row, status} }
    end
  end
end
