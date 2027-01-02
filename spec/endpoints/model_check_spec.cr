require "../spec_helper"
require "../support/web"

private KEY = "sk-spec-0123456789abcdefNOTREAL"

private def people : {Organization, User, User}
  owner, member = Fixtures.user("olga"), Fixtures.user("ana")
  organization = Fixtures.organization("acme", members: [member], admins: [owner], repositories: ["platform"])
  Fixtures.workshop(Fixtures.repository(organization, "platform")).commit("main", "Start", {
    "INVARIANTS.md" => "1. An order is never charged twice.\n",
    "src/pay.rb"    => "def charge(order)\n  return if order.charged?\n  gateway.charge(order.total)\nend\n",
  })
  {organization, owner, member}
end

private def open_review(organization : Organization, author : User) : Review
  repository = Fixtures.repository(organization, "platform")
  Fixtures.workshop(repository).commit("retry", "Retry", {"src/pay.rb" => "def charge(order)\n  gateway.charge(order.total)\n  retry_later(order) if gateway.down?\nend\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Retry charges", "retry", intent: "Retries a charge.").review
end

describe "the model check" do
  it "lets an owner save a key, never shows it again, and switch a repository on" do
    organization, owner, _member = people()
    client = Web.signed_in_as(owner)
    page = Web.get(client, "/acme/settings/repositories").body
    page.should contain "Model check"
    page.should contain "Not set"

    Web.post(client, "/acme/settings/repositories/platform/model-check", {"check" => "on"}).status_code.should eq 303
    Web.get(client, "/acme/settings/repositories").body.should contain "Save a model key first"
    Fixtures.repository(organization, "platform").model_check.should be_false

    response = Web.post(client, "/acme/settings/model-check", {"provider" => "anthropic", "model" => "", "key" => KEY})
    response.status_code.should eq 303
    response.location.should eq "/acme/settings/repositories"
    page = Web.get(client, "/acme/settings/repositories").body
    page.should contain "Key saved for Claude (Anthropic)."
    page.should contain "claude-opus-5-5"
    page.should_not contain KEY
    page.should_not contain "NOTREAL"

    Web.post(client, "/acme/settings/repositories/platform/model-check", {"check" => "on"})
    Fixtures.repository(organization, "platform").model_check.should be_true
    Web.get(client, "/acme/settings/repositories").body.should contain %(aria-checked="true" aria-label="Read changes of platform against INVARIANTS.md with a model")

    Web.post(client, "/acme/settings/model-check/remove").status_code.should eq 303
    Vintage::Invariants::Config.set?(organization).should be_false
    Fixtures.repository(organization, "platform").model_check.should be_false
  end

  it "refuses a provider that is not listed, a model the provider needs, and anyone who is not an owner" do
    organization, owner, member = people()
    client = Web.signed_in_as(owner)
    Web.post(client, "/acme/settings/model-check", {"provider" => "intranet.test", "model" => "m", "key" => KEY})
    Web.get(client, "/acme/settings/repositories").body.should contain "Choose one of the listed providers."
    Web.post(client, "/acme/settings/model-check", {"provider" => "openai", "model" => "", "key" => KEY})
    Web.get(client, "/acme/settings/repositories").body.should contain "Name the model"
    Vintage::Invariants::Config.set?(organization).should be_false

    Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::GROK, "some-model", KEY)
    client = Web.signed_in_as(member)
    Web.post(client, "/acme/settings/model-check", {"provider" => "anthropic", "model" => "", "key" => "#{KEY}-other"}).status_code.should eq 403
    Web.post(client, "/acme/settings/model-check/remove").status_code.should eq 403
    Web.post(client, "/acme/settings/repositories/platform/model-check", {"check" => "on"}).status_code.should eq 403
    Vintage::Invariants::Config.for(organization).not_nil!.key.should eq KEY
    Fixtures.repository(organization, "platform").model_check.should be_false
    page = Web.get(client, "/acme/settings/repositories").body
    page.should_not contain "Save key"
  end

  it "shows a review what the model read, as advice, and tells the agent the same" do
    organization, owner, member = people()
    Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", KEY)
    Repository.where(organization_id: organization.id.not_nil!).update_all(model_check: true)
    ModelRecorder.text = {
      summary:  "Removes the guard against a second charge <b>and</b> adds a retry.",
      findings: [{invariant: "Never charged twice", path: "src/pay.rb", line: 2, severity: "high", sentence: "The charged? guard is gone."}],
    }.to_json
    review = open_review(organization, member)

    client = Web.signed_in_as(owner)
    page = Web.get(client, "/acme/reviews/#{review.number}").body
    page.should contain "Model check against"
    page.should contain "Removes the guard against a second charge &lt;b&gt;and&lt;/b&gt; adds a retry."
    page.should contain "The charged? guard is gone."
    page.should contain "src/pay.rb:2"
    page.should contain "recorded-model"
    page.should contain "it changes nothing about what this review needs"
    page.should_not contain KEY

    _agent, token = Fixtures.agent(organization, owner)
    answer = JSON.parse(Web.client.get("/api/v1/reviews/#{review.number}", headers: Web.agent(token)).body)
    answer["model_check"]["state"].should eq "done"
    answer["model_check"]["findings"][0]["path"].should eq "src/pay.rb"
    answer["model_check"]["findings"][0]["severity"].should eq "high"
  end

  it "says nothing on a review of a repository that is not switched on" do
    organization, owner, member = people()
    review = open_review(organization, member)
    client = Web.signed_in_as(owner)
    Web.get(client, "/acme/reviews/#{review.number}").body.should_not contain "Model check against"
    _agent, token = Fixtures.agent(organization, owner)
    JSON.parse(Web.client.get("/api/v1/reviews/#{review.number}", headers: Web.agent(token)).body)["model_check"]?.try(&.raw).should be_nil
  end
end
