module Vintage
  # Forgets the organization's Slack channel. Owners only.
  struct Notifications::SlackRemoveEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/notifications/slack/remove"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      Notify::Slack.remove(organization)
      Session.session.flash["notice"] = "Slack channel removed. Nothing more is posted there."
      redirect to: "/#{organization.slug}/settings/notifications", status: 303
    end
  end
end
