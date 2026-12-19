require "../../spec_helper"

private HOOK = "https://hooks.slack.com/services/T0SPEC/B0SPEC/notarealsecret"

private record Desk, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def desk : Desk
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  Desk.new(organization, ana, ben, repository, Fixtures.seeded(repository))
end

private def change(desk : Desk, title : String = "Spell out six") : Review
  desk.workshop.commit("six", title, {"src/app.rb" => "line six\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(desk.repository, Fixtures.author(desk.ana), title, "six").review
end

describe Vintage::Notify::Slack do
  it "accepts only an incoming-webhook address of Slack" do
    Vintage::Notify::Slack.valid?(HOOK).should be_true
    [
      "http://hooks.slack.com/services/T0/B0/x",
      "https://hooks.slack.com.evil.test/services/T0/B0/x",
      "https://evil.test/services/T0/B0/x",
      "https://hooks.slack.com:8443/services/T0/B0/x",
      "https://user:pass@hooks.slack.com/services/T0/B0/x",
      "https://hooks.slack.com/services/T0/B0/x?redirect=1",
      "https://hooks.slack.com/workflows/T0/x",
      "https://hooks.slack.com/services/../../x",
      "https://169.254.169.254/services/x",
      "not an address",
    ].each { |address| Vintage::Notify::Slack.valid?(address).should be_false }
  end

  it "keeps the address sealed" do
    desk = desk()
    expect_raises(Vintage::Notify::Slack::Failed) { Vintage::Notify::Slack.set(desk.organization, "https://evil.test/hook") }
    Vintage::Notify::Slack.set?(desk.organization.id.not_nil!).should be_false

    Vintage::Notify::Slack.set(desk.organization, HOOK)
    Setting.all.map(&.value).join.should_not contain "notarealsecret"
    Vintage::Notify::Slack.set?(desk.organization.id.not_nil!).should be_true
  end

  it "posts nothing while no channel is set" do
    desk = desk()
    change(desk)
    SlackRecorder.posts.should be_empty
  end

  it "posts an event once to the channel, with a link to the review, however many people are told" do
    desk = desk()
    Vintage::Notify::Slack.set(desk.organization, HOOK)
    review = change(desk)
    revision = Vintage::Landing::Queue.target(review).not_nil!
    2.times { Vintage::Notify.approval_needed(review, revision, desk.organization) }

    SlackRecorder.posts.size.should eq 1
    SlackRecorder.posts.first[0].should eq HOOK
    text = SlackRecorder.texts.first
    text.should start_with "V-1 is waiting for approval: Spell out six."
    text.should end_with "<#{Vintage::Address.base}/acme/reviews/1|Open V-1>"
  end

  it "cannot be made to ping a channel or forge a link by what a title says" do
    desk = desk()
    Vintage::Notify::Slack.set(desk.organization, HOOK)
    change(desk, "<!channel> look at <https://evil.test|this> & that")

    text = SlackRecorder.texts.first
    text.should contain "&lt;!channel&gt; look at &lt;https://evil.test|this&gt; &amp; that"
    text.should_not contain "<!channel>"
  end

  it "keeps why a post failed for the settings card, without the address, and does not fail what caused it" do
    desk = desk()
    Vintage::Notify::Slack.set(desk.organization, HOOK)
    SlackRecorder.status = 404
    review = change(desk)

    review.should be_a Review
    Notification.where(kind: Vintage::Notify::APPROVAL_NEEDED).count.should be > 0
    error = Vintage::Notify::Slack.last_error(desk.organization).not_nil!
    error.should start_with "Slack answered 404. The address may have been removed in Slack."
    error.should_not contain "hooks.slack.com"

    SlackRecorder.status = 200
    Vintage::Notify::Slack.test(desk.organization, "@ana")
    Vintage::Notify::Slack.last_error(desk.organization).should be_nil
    SlackRecorder.texts.last.should start_with "@ana connected this channel to Vintage for acme."
  end

  it "says a test message did not go through" do
    desk = desk()
    Vintage::Notify::Slack.set(desk.organization, HOOK)
    SlackRecorder.status = 500
    expect_raises(Vintage::Notify::Slack::Failed, "Slack answered 500.") { Vintage::Notify::Slack.test(desk.organization, "@ana") }
  end

  it "forgets the address and its error when removed" do
    desk = desk()
    Vintage::Notify::Slack.set(desk.organization, HOOK)
    Vintage::Notify::Slack.remove(desk.organization)
    Setting.count.should eq 0
    change(desk)
    SlackRecorder.posts.should be_empty
  end
end
