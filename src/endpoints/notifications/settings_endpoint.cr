module Vintage
  # Where an organization's notifications go besides Vintage. Members see whether a Slack channel is set;
  # owners set, test and remove it.
  struct Notifications::SettingsEndpoint
    include Azu::Endpoint(NoInput, Notifications::SettingsPage)
    include Tenancy

    get "/:org/settings/notifications"

    def call : Notifications::SettingsPage
      user = viewer!
      organization = organization!
      admin = organization_admin?(organization)
      Notifications::SettingsPage.new(shell(user, organization, "settings", access(organization, user)), organization,
        Notify::Slack.set?(organization.id.not_nil!), admin ? Notify::Slack.last_error(organization) : nil, admin, flash_messages)
    end
  end
end
