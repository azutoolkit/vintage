require "../spec_helper"
require "../support/web"

private HOOK = "https://hooks.slack.com/services/T0SPEC/B0SPEC/notarealsecret"

private def people : {Organization, User, User}
  owner, member = Fixtures.user("olga"), Fixtures.user("ana")
  organization = Fixtures.organization("acme", members: [member], admins: [owner], repositories: ["platform"])
  {organization, owner, member}
end

describe "the notification settings" do
  it "lets an owner set a Slack channel, never shows the address again, and sends a test message" do
    organization, owner, _member = people()
    client = Web.signed_in_as(owner)
    Web.get(client, "/acme/settings/notifications").body.should contain "Not set"

    response = Web.post(client, "/acme/settings/notifications/slack", {"address" => HOOK})
    response.status_code.should eq 303
    response.location.should eq "/acme/settings/notifications"
    body = Web.get(client, "/acme/settings/notifications").body
    body.should contain "Slack channel saved."
    body.should contain "Set"
    body.should_not contain "notarealsecret"
    body.should_not contain "T0SPEC"

    Web.post(client, "/acme/settings/notifications/slack/test").status_code.should eq 303
    SlackRecorder.texts.should eq ["@olga connected this channel to Vintage for acme. Reviews that wait for approval, landings and failing default branches are posted here."]
    Web.get(client, "/acme/settings/notifications").body.should contain "Test message sent."
    Vintage::Notify::Slack.set?(organization.id.not_nil!).should be_true
  end

  it "refuses an address that is not Slack's, and says so" do
    organization, owner, _member = people()
    client = Web.signed_in_as(owner)
    Web.post(client, "/acme/settings/notifications/slack", {"address" => "https://intranet.test/hook"}).status_code.should eq 303
    Web.get(client, "/acme/settings/notifications").body.should contain "That is not an incoming-webhook address of Slack."
    Vintage::Notify::Slack.set?(organization.id.not_nil!).should be_false
  end

  it "tells the owner why a test message did not go through, without the address" do
    _organization, owner, _member = people()
    client = Web.signed_in_as(owner)
    Web.post(client, "/acme/settings/notifications/slack", {"address" => HOOK})
    SlackRecorder.status = 404
    Web.post(client, "/acme/settings/notifications/slack/test").status_code.should eq 303

    body = Web.get(client, "/acme/settings/notifications").body
    body.should contain "The test message did not go through. Slack answered 404."
    body.should contain "The last message did not go through."
    body.should_not contain "hooks.slack.com/services/T0SPEC"
  end

  it "removes the channel" do
    organization, owner, _member = people()
    client = Web.signed_in_as(owner)
    Web.post(client, "/acme/settings/notifications/slack", {"address" => HOOK})
    Web.post(client, "/acme/settings/notifications/slack/remove").status_code.should eq 303
    Vintage::Notify::Slack.set?(organization.id.not_nil!).should be_false
    Web.get(client, "/acme/settings/notifications").body.should contain "Slack channel removed."
  end

  it "shows a member only whether a channel is set, and refuses them every change" do
    organization, _owner, member = people()
    Vintage::Notify::Slack.set(organization, HOOK)
    client = Web.signed_in_as(member)
    body = Web.get(client, "/acme/settings/notifications").body
    body.should contain "Set"
    body.should contain "Owners of acme on GitHub choose the channel."
    body.should_not contain %(name="address")

    Web.post(client, "/acme/settings/notifications/slack", {"address" => "https://hooks.slack.com/services/T1/B1/other"}).status_code.should eq 403
    Web.post(client, "/acme/settings/notifications/slack/test").status_code.should eq 403
    Web.post(client, "/acme/settings/notifications/slack/remove").status_code.should eq 403
    Vintage::Settings.get("slack.webhook.#{organization.id}").should eq HOOK
    SlackRecorder.posts.should be_empty
  end

  it "does not exist for someone outside the organization" do
    people()
    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve])
    client = Web.signed_in_as(eve)
    Web.get(client, "/acme/settings/notifications").status_code.should eq 404
    Web.post(client, "/acme/settings/notifications/slack", {"address" => HOOK}).status_code.should eq 404
  end
end
