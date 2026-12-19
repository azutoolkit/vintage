module Vintage
  # Sets the organization's Slack channel. Owners only. The address is kept sealed and never shown again.
  struct Notifications::SlackEndpoint
    include Azu::Endpoint(Notifications::SlackRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/notifications/slack"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      address = slack_request.address.strip
      if Notify::Slack.valid?(address)
        Notify::Slack.set(organization, address)
        Session.session.flash["notice"] = "Slack channel saved. Send a test message to see it arrive."
      else
        Session.session.flash["error"] = "That is not an incoming-webhook address of Slack. It starts with https://hooks.slack.com/services/."
      end
      redirect to: "/#{organization.slug}/settings/notifications", status: 303
    end
  end
end
