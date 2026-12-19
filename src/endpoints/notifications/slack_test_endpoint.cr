module Vintage
  # Posts a test message to the organization's Slack channel. Owners only.
  struct Notifications::SlackTestEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/notifications/slack/test"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      if !Notify::Slack.set?(organization.id.not_nil!)
        Session.session.flash["error"] = "No Slack channel is set."
      else
        begin
          Notify::Slack.test(organization, user.handle)
          Session.session.flash["notice"] = "Test message sent. Look for it in the channel."
        rescue ex : Notify::Slack::Failed
          Session.session.flash["error"] = "The test message did not go through. #{ex.message}"
        end
      end
      redirect to: "/#{organization.slug}/settings/notifications", status: 303
    end
  end
end
