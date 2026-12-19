require "../../spec_helper"
require "openssl/hmac"

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

private def signature(body : String, secret : String = "hook-secret") : String
  "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, secret, body)}"
end

private def deliver(event : String, payload, delivery_id : String = Random::Secure.hex(8), secret : String = "hook-secret")
  body = payload.to_json
  Vintage::Webhooks::Receive.call(body, signature(body, secret), delivery_id, event)
end

describe Vintage::Webhooks::Receive do
  it "answers not configured before the app exists" do
    deliver("ping", {zen: "Keep it logically awesome."}).should eq Vintage::Webhooks::Receive::Outcome::NotConfigured
    WebhookDelivery.count.should eq 0
  end

  it "refuses a wrong or missing signature and stores nothing" do
    Fixtures.app
    body = {action: "created", installation: {id: 77}}.to_json

    Vintage::Webhooks::Receive.call(body, signature(body, "another-secret"), "d-1", "installation").bad_signature?.should be_true
    Vintage::Webhooks::Receive.call(body, nil, "d-1", "installation").bad_signature?.should be_true
    Vintage::Webhooks::Receive.call(body + " ", signature(body), "d-1", "installation").bad_signature?.should be_true
    WebhookDelivery.count.should eq 0
  end

  it "refuses a signed delivery without its headers, or one that is not a JSON object" do
    Fixtures.app
    body = {zen: "x"}.to_json

    Vintage::Webhooks::Receive.call(body, signature(body), nil, "ping").malformed?.should be_true
    Vintage::Webhooks::Receive.call(body, signature(body), "d-1", nil).malformed?.should be_true
    Vintage::Webhooks::Receive.call("[1]", signature("[1]"), "d-1", "ping").malformed?.should be_true
    Vintage::Webhooks::Receive.call("not json", signature("not json"), "d-1", "ping").malformed?.should be_true
  end

  it "syncs the installation when the app is installed" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    github.member(acme, "dkim", admin: true)
    github.repository(acme, "platform")

    deliver("installation", {action: "created", installation: {id: 77}}, "d-install").accepted?.should be_true

    Organization.find_by!(installation_id: 77_i64).login.should eq "acme"
    Repository.count.should eq 1
    delivery = WebhookDelivery.find_by!(delivery_id: "d-install")
    delivery.state.should eq WebhookDelivery::PROCESSED
    delivery.action.should eq "created"
    delivery.installation_id.should eq 77
  end

  it "handles a delivery once: a replay changes nothing" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    deliver("installation", {action: "created", installation: {id: 77}}, "d-install")
    calls = github.calls.size
    github.repository(acme, "added-later")

    deliver("installation", {action: "created", installation: {id: 77}}, "d-install").duplicate?.should be_true

    github.calls.size.should eq calls
    Repository.count.should eq 0
    WebhookDelivery.count.should eq 1
  end

  it "follows repository, member and team events with a new sync" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    github.member(acme, "dkim", admin: true)
    deliver("installation", {action: "created", installation: {id: 77}})

    github.repository(acme, "platform")
    deliver("installation_repositories", {action: "added", installation: {id: 77}}).accepted?.should be_true
    Repository.count.should eq 1

    github.member(acme, "mchen")
    deliver("organization", {action: "member_added", installation: {id: 77}})
    Membership.count.should eq 2
  end

  it "marks the organization when the app is suspended or removed" do
    Fixtures.app
    github.install("acme", 77_i64)
    deliver("installation", {action: "created", installation: {id: 77}})

    deliver("installation", {action: "suspend", installation: {id: 77}})
    Organization.find_by!(installation_id: 77_i64).state.should eq Organization::SUSPENDED

    deliver("installation", {action: "deleted", installation: {id: 77}})
    Organization.find_by!(installation_id: 77_i64).state.should eq Organization::REMOVED
  end

  it "keeps events it has no use for yet, marked ignored" do
    Fixtures.app
    deliver("star", {action: "created", installation: {id: 77}}, "d-star").accepted?.should be_true
    WebhookDelivery.find_by!(delivery_id: "d-star").state.should eq WebhookDelivery::IGNORED

    deliver("ping", {zen: "x"}, "d-ping")
    WebhookDelivery.find_by!(delivery_id: "d-ping").state.should eq WebhookDelivery::PROCESSED
  end

  it "records a failure and lets a later run finish the same delivery" do
    Fixtures.app
    github.install("acme", 77_i64)
    github.failure = Vintage::GitHub::Error.new(502, "GitHub answered 502: Bad Gateway")

    expect_raises(Vintage::GitHub::Error) { deliver("installation", {action: "created", installation: {id: 77}}, "d-fail") }
    delivery = WebhookDelivery.find_by!(delivery_id: "d-fail")
    delivery.state.should eq WebhookDelivery::FAILED
    delivery.error.to_s.should contain "502"

    github.failure = nil
    Vintage::Webhooks::Process.new(github).run(delivery)
    WebhookDelivery.find_by!(delivery_id: "d-fail").state.should eq WebhookDelivery::PROCESSED
    Organization.count.should eq 1
  end

  it "adds a revision to the reviews that follow a pushed branch" do
    Fixtures.app
    mchen = Fixtures.user("mchen")
    organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
    repository = Fixtures.repository(organization, "platform")
    workshop = Fixtures.seeded(repository)
    workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "A", "feature").review
    pushed = workshop.commit("feature", "Two", {"a.txt" => "2\n"})
    push = {ref: "refs/heads/feature", after: pushed, deleted: false, repository: {id: repository.github_id},
            sender: {login: "sec-agent-04"}}

    deliver("push", push).accepted?.should be_true

    revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    revisions.map(&.head_sha).last.should eq pushed
    revisions.last.author_name.should eq "sec-agent-04"
    revisions.last.state.should eq Revision::READY

    # The same commit again, a push to another branch, and a deleted branch change nothing.
    deliver("push", push).accepted?.should be_true
    deliver("push", push.merge({ref: "refs/heads/elsewhere"})).accepted?.should be_true
    deliver("push", push.merge({after: "0" * 40, deleted: true})).accepted?.should be_true
    deliver("push", push.merge({ref: "refs/tags/v1"})).accepted?.should be_true
    Revision.where(review_id: review.id.not_nil!).count.should eq 2
    WebhookDelivery.where(state: WebhookDelivery::IGNORED).count.should eq 4
  end
end
