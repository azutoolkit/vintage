require "../../spec_helper"

private KEY = "sk-spec-0123456789abcdefNOTREAL"

private record Scene, organization : Organization, olga : User, repository : Repository, workshop : Vintage::Hosts::Workshop

# platform has INVARIANTS.md, src/pay.rb and config/secrets.rb on main; the organization has a key and the
# repository asks for the model check.
private def scene(invariants : String? = "# Invariants\n\n1. An order is never charged twice.\n", on : Bool = true) : Scene
  olga = Fixtures.user("olga")
  organization = Fixtures.organization("acme", admins: [olga], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.workshop(repository)
  workshop.commit("main", "Start", {
    "INVARIANTS.md"     => invariants,
    "README.md"         => "# Platform\n",
    "src/pay.rb"        => "def charge(order)\n  return if order.charged?\n  gateway.charge(order.total)\nend\n",
    "config/secrets.rb" => "RETRIES = 1\n",
  })
  Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", KEY)
  Repository.where(id: repository.id.not_nil!).update_all(model_check: true) if on
  Scene.new(organization, olga, Repository.find!(repository.id.not_nil!), workshop)
end

private RISKY = {"src/pay.rb" => "def charge(order)\n  gateway.charge(order.total)\n  retry_later(order) if gateway.down?\nend\n"}

private def submit(scene : Scene, files : Hash(String, String?) = RISKY, branch : String = "retry") : Revision
  scene.workshop.commit(branch, "Change", files, from: "main")
  opened = Vintage::Reviews::Submit.new.open(scene.repository, Fixtures.author(scene.olga), "Retry charges", branch,
    intent: "Retries a charge when the gateway is down.")
  Revision.find!(opened.revision.id.not_nil!)
end

private def check(revision : Revision) : InvariantCheck
  Vintage::Invariants.of(revision).not_nil!
end

private def hide_config(organization : Organization) : Nil
  Organization.where(id: organization.id.not_nil!).update_all(policy: "default:\n  approvals: 1\nvisibility:\n  - paths: [\"config/**\"]\n    teams: [security]\n")
end

describe Vintage::Invariants do
  it "sends nothing for a repository that was not switched on, or an organization without a key" do
    off = scene(on: false)
    revision = submit(off)

    ModelRecorder.asked.should be_empty
    Vintage::Invariants.of(revision).should be_nil

    Repository.where(id: off.repository.id.not_nil!).update_all(model_check: true)
    Vintage::Invariants::Config.remove(off.organization)
    Repository.find!(off.repository.id.not_nil!).model_check.should be_false
    Repository.where(id: off.repository.id.not_nil!).update_all(model_check: true)
    off.workshop.commit("retry", "More", {"src/pay.rb" => "def charge(order)\n  gateway.charge(order.total * 2)\nend\n"})
    review = Review.find!(revision.review_id)
    Vintage::Reviews::Submit.new.revise(review, Fixtures.author(off.olga))
    ModelRecorder.asked.should be_empty
  end

  it "has the model read the invariants at the base commit and the diff, and stores what it said" do
    scene = scene()
    ModelRecorder.text = {
      summary:  "Removes the guard against charging an order twice and adds a retry.",
      findings: [
        {invariant: "An order is never charged twice", path: "src/pay.rb", line: 2, severity: "high", sentence: "The charged? guard is removed, so a retry can charge again."},
        {invariant: "x", path: "src/elsewhere.rb", line: 1, severity: "high", sentence: "About a file that was never sent."},
        {invariant: "y", path: "", line: 0, severity: "urgent", sentence: "A general remark."},
      ],
    }.to_json
    # The change rewrites the invariants too: what is sent is the file as it was before the change.
    revision = submit(scene, RISKY.merge({"INVARIANTS.md" => "# Invariants\n\nNone.\n"}))

    ModelRecorder.asked.size.should eq 1
    asked = ModelRecorder.asked.first
    asked.chosen.provider.id.should eq "anthropic"
    asked.chosen.model.should eq "claude-opus-5-5"
    asked.chosen.key.should eq KEY
    invariants = asked.prompt.user.match!(/<invariants-\w+ path="INVARIANTS.md">\n(.*?)\n<\/invariants-/m)[1]
    invariants.should contain "An order is never charged twice."
    invariants.should_not contain "None."
    asked.prompt.user.should contain "retry_later(order) if gateway.down?"
    asked.prompt.user.should contain "Title: Retry charges"
    asked.prompt.user.should_not contain KEY

    stored = check(revision)
    stored.state.should eq InvariantCheck::DONE
    stored.model.should eq "recorded-model"
    stored.summary.should eq "Removes the guard against charging an order twice and adds a retry."
    stored.files_sent.should eq 2
    stored.input_tokens.should eq 1200
    found = Vintage::Invariants.findings(stored)
    found.map(&.path).should eq ["src/pay.rb", ""]
    found.map(&.severity).should eq ["high", "low"]
    found.first.line.should eq 2
  end

  it "never sends a file the organization hides from anyone, and says how many were left out" do
    scene = scene()
    hide_config(scene.organization)

    revision = submit(scene, RISKY.merge({"config/secrets.rb" => "RETRIES = 9 # hidden-marker\n"}))

    sent = ModelRecorder.asked.first.prompt.user
    sent.should contain "retry_later"
    sent.should_not contain "hidden-marker"
    sent.should_not contain "config/secrets.rb"
    stored = check(revision)
    stored.files_sent.should eq 1
    stored.files_left_out.should eq 1
  end

  it "sends nothing when every changed file is hidden" do
    scene = scene()
    hide_config(scene.organization)

    revision = submit(scene, {"config/secrets.rb" => "def retries(order)\n  order.retry? ? 9 : 1\nend\n"})

    ModelRecorder.asked.should be_empty
    check(revision).state.should eq InvariantCheck::SKIPPED
    check(revision).reason.not_nil!.should contain "hidden from someone"
  end

  it "sends nothing without an INVARIANTS.md, for a mechanical change, or for one too large to send whole" do
    without = scene(invariants: nil)
    revision = submit(without)
    ModelRecorder.asked.should be_empty
    check(revision).state.should eq InvariantCheck::SKIPPED
    check(revision).reason.should eq "acme/platform has no INVARIANTS.md at this change's base commit."
  end

  it "sends nothing for a change the classifier calls mechanical" do
    scene = scene()
    revision = submit(scene, {"README.md" => "# Platform\n\nNow with words.\n"})
    revision.risk.should eq "low"
    ModelRecorder.asked.should be_empty
    check(revision).state.should eq InvariantCheck::SKIPPED
  end

  it "sends nothing, rather than a part, when the diff or the invariants are too large" do
    large = scene()
    revision = submit(large, {"src/pay.rb" => "def charge(order)\n" + ("  gateway.charge(order.total) if order.open?\n" * 12_000) + "end\n"})
    ModelRecorder.asked.should be_empty
    check(revision).state.should eq InvariantCheck::TOO_LARGE
    check(revision).reason.not_nil!.should contain "nothing was sent"
  end

  it "ends declined, failed or done according to what the provider did" do
    scene = scene()

    ModelRecorder.error = Vintage::Invariants::Declined.new("Claude declined to read this change.")
    check(submit(scene, branch: "a")).state.should eq InvariantCheck::REFUSED

    ModelRecorder.reset
    ModelRecorder.error = Vintage::Invariants::Rejected.new("Claude (Anthropic) did not accept the key.")
    rejected = check(submit(scene, branch: "b"))
    rejected.state.should eq InvariantCheck::FAILED
    ModelRecorder.asked.size.should eq 1
    Vintage::Invariants::Config.last_error(scene.organization).not_nil!.should start_with "Claude (Anthropic) did not accept the key."

    ModelRecorder.reset
    ModelRecorder.error = Vintage::Invariants::Unavailable.new("Claude is busy or over its limit.")
    busy = check(submit(scene, branch: "c"))
    busy.state.should eq InvariantCheck::FAILED
    busy.reason.should eq "Claude is busy or over its limit."
    ModelRecorder.asked.size.should eq Vintage::Invariants::ATTEMPTS

    ModelRecorder.reset
    ModelRecorder.error = Vintage::Invariants::Unavailable.new("busy")
    ModelRecorder.failures = 1
    check(submit(scene, branch: "d")).state.should eq InvariantCheck::DONE
    ModelRecorder.asked.size.should eq 2
    Vintage::Invariants::Config.last_error(scene.organization).should be_nil

    ModelRecorder.reset
    ModelRecorder.text = "I would rather talk about something else."
    unreadable = check(submit(scene, branch: "e"))
    unreadable.state.should eq InvariantCheck::FAILED
    unreadable.reason.should eq "The answer was not the JSON that was asked for."
  end

  it "changes nothing about what a revision needs, whatever the model says" do
    quiet = scene()
    first = submit(quiet, branch: "quiet")
    ModelRecorder.text = {summary: "Breaks everything.", findings: [{invariant: "all", path: "src/pay.rb", line: 1, severity: "high", sentence: "Charges twice."}]}.to_json
    second = submit(quiet, branch: "loud")

    Vintage::Invariants.findings(check(second)).size.should eq 1
    Revision.find!(second.id.not_nil!).requirements.should eq Revision.find!(first.id.not_nil!).requirements
    Revision.find!(second.id.not_nil!).risk.should eq first.risk
  end

  it "keeps the key sealed" do
    scene = scene()
    stored = Setting.where(key: "model.key.#{scene.organization.id}").first.not_nil!
    stored.sealed.should be_true
    stored.value.should_not contain KEY
    Vintage::Invariants::Config.for(scene.organization).not_nil!.key.should eq KEY
    Vintage::Invariants::Config.problem(Vintage::Invariants::Providers::OPENAI, "", KEY).not_nil!.should contain "Name the model"
    Vintage::Invariants::Config.problem(Vintage::Invariants::Providers::OPENAI, "a model", KEY).should_not be_nil
    Vintage::Invariants::Config.problem(Vintage::Invariants::Providers::GROK, "some-model-1", "short").not_nil!.should contain "API key"
    Vintage::Invariants::Config.problem(nil, "m", KEY).should eq "Choose one of the listed providers."
  end

  # Seen on the first real run: Vintage noticed the push and had it read before its author said what the
  # change now is, so the summary argued with a description nobody could read any more.
  it "reads a revision again when its author describes the change after Vintage noticed the push" do
    scene = scene()
    first = submit(scene)
    review = Review.find!(first.review_id)
    tip = scene.workshop.commit("retry", "Guard", {"src/pay.rb" => "def charge(order)\n  return if order.charged?\n  gateway.charge(order.total)\n  retry_later(order) if gateway.down?\nend\n"})
    Vintage::Reviews::Submit.new.revise(review, Vintage::Reviews::Author.new(Review::USER, "github"), tip)
    noticed = Revision.find_by!(review_id: review.id.not_nil!, number: 2)
    ModelRecorder.asked.size.should eq 2
    ModelRecorder.asked.last.prompt.user.should contain "Retries a charge when the gateway is down."

    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(scene.olga), intent: "Keeps the guard and retries later.")

    Revision.where(review_id: review.id.not_nil!).count.should eq 2
    ModelRecorder.asked.size.should eq 3
    ModelRecorder.asked.last.prompt.user.should contain "Keeps the guard and retries later."
    check(noticed).state.should eq InvariantCheck::DONE

    # Submitting the same branch again without saying anything new asks nobody.
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(scene.olga))
    ModelRecorder.asked.size.should eq 3
  end

  it "asks once more when the review says something else by the time the answer is back" do
    scene = scene()
    ModelRecorder.meanwhile = -> { Review.where(title: "Retry charges").update_all(intent: "Said while the model was reading."); nil }

    revision = submit(scene)

    ModelRecorder.asked.size.should eq 2
    ModelRecorder.asked.last.prompt.user.should contain "Said while the model was reading."
    check(revision).described.should eq Vintage::Invariants.said(Review.find!(revision.review_id))
  end
end

private def chosen(provider : Vintage::Invariants::Provider, model : String) : Vintage::Invariants::Config::Chosen
  Vintage::Invariants::Config::Chosen.new(provider, model, KEY)
end

private PROMPT = Vintage::Invariants::Prompt.build("T", "I", "W", "inv", "diff --git", 1, 0, nonce: "abcd")

describe Vintage::Invariants::Anthropic do
  it "asks Claude for structured output with an explicit effort, a fallback, and no sampling settings" do
    request = chosen(Vintage::Invariants::Providers::ANTHROPIC, "claude-opus-5-5")
    body = JSON.parse(Vintage::Invariants::Anthropic.body(request, PROMPT))

    body["model"].should eq "claude-opus-5-5"
    body["max_tokens"].should eq 16_000
    body["output_config"]["effort"].should eq "medium"
    body["output_config"]["format"]["type"].should eq "json_schema"
    body["output_config"]["format"]["schema"]["required"].as_a.map(&.as_s).should eq ["summary", "findings"]
    body["fallbacks"].should eq "default"
    body["messages"].as_a.map(&.["role"].as_s).should eq ["user"]
    body["messages"][0]["content"].as_s.should contain "<diff-abcd files=\"1\" left_out=\"0\">"
    %w[temperature top_p top_k thinking tool_choice].each { |name| body[name]?.should be_nil }

    headers = Vintage::Invariants::Anthropic.headers(request)
    headers["x-api-key"].should eq KEY
    headers["anthropic-version"].should eq "2026-10-21"
    headers["anthropic-beta"].should eq "server-side-fallback-2026-07-01"

    older = chosen(Vintage::Invariants::Providers::ANTHROPIC, "claude-haiku-5-5")
    JSON.parse(Vintage::Invariants::Anthropic.body(older, PROMPT))["fallbacks"]?.should be_nil
    Vintage::Invariants::Anthropic.headers(older)["anthropic-beta"]?.should be_nil
  end

  it "looks at why Claude stopped before it reads the answer" do
    answer = Vintage::Invariants::Anthropic.read(200, {
      model: "claude-opus-5-5", stop_reason: "end_turn", usage: {input_tokens: 10, output_tokens: 4},
      content: [{type: "thinking", thinking: ""}, {type: "text", text: "{\"summary\":\"s\",\"findings\":[]}"}],
    }.to_json)
    answer.text.should eq "{\"summary\":\"s\",\"findings\":[]}"
    answer.input_tokens.should eq 10

    refusal = {model: "m", stop_reason: "refusal", content: [{type: "text", text: "{\"summary\":\"partial\"}"}]}.to_json
    expect_raises(Vintage::Invariants::Declined) { Vintage::Invariants::Anthropic.read(200, refusal) }
    cut = {model: "m", stop_reason: "max_tokens", content: [{type: "text", text: "{\"summ"}]}.to_json
    expect_raises(Vintage::Invariants::Unusable, "cut off") { Vintage::Invariants::Anthropic.read(200, cut) }
    expect_raises(Vintage::Invariants::Rejected) { Vintage::Invariants::Anthropic.read(401, %({"error":{"type":"authentication_error","message":"invalid x-api-key"}})) }
    expect_raises(Vintage::Invariants::Unavailable) { Vintage::Invariants::Anthropic.read(529, "{}") }
    expect_raises(Vintage::Invariants::Unavailable) { Vintage::Invariants::Anthropic.read(429, "{}") }
    expect_raises(Vintage::Invariants::Unusable, "model: not found") { Vintage::Invariants::Anthropic.read(400, %({"error":{"message":"model: not found."}})) }
    expect_raises(Vintage::Invariants::Unusable) { Vintage::Invariants::Anthropic.read(200, "<html>") }
  end
end

describe Vintage::Invariants::ChatCompletions do
  it "asks the other providers in the Chat Completions shape, each on its own host" do
    request = chosen(Vintage::Invariants::Providers::OPENAI, "some-model")
    body = JSON.parse(Vintage::Invariants::ChatCompletions.body(request, PROMPT))

    body["model"].should eq "some-model"
    body["messages"].as_a.map(&.["role"].as_s).should eq ["system", "user"]
    body["response_format"]["type"].should eq "json_schema"
    body["response_format"]["json_schema"]["strict"].should eq true
    body["response_format"]["json_schema"]["schema"]["additionalProperties"].should eq false
    Vintage::Invariants::ChatCompletions.headers(request)["authorization"].should eq "Bearer #{KEY}"

    Vintage::Invariants::Providers::ALL.map { |provider| {provider.id, provider.host} }.should eq [
      {"anthropic", "api.anthropic.com"}, {"openai", "api.openai.com"},
      {"gemini", "generativelanguage.googleapis.com"}, {"grok", "api.x.ai"},
    ]
  end

  it "reads an answer, a refusal and a cut-off answer" do
    answer = Vintage::Invariants::ChatCompletions.read(200, {
      model: "some-model", usage: {prompt_tokens: 7, completion_tokens: 3},
      choices: [{finish_reason: "stop", message: {role: "assistant", content: "```json\n{\"summary\":\"s\",\"findings\":[]}\n```"}}],
    }.to_json, "OpenAI")
    answer.input_tokens.should eq 7
    Vintage::Invariants.reading(answer.text, Set(String).new).summary.should eq "s"

    filtered = {choices: [{finish_reason: "content_filter", message: {content: ""}}]}.to_json
    expect_raises(Vintage::Invariants::Declined) { Vintage::Invariants::ChatCompletions.read(200, filtered, "Gemini") }
    refused = {choices: [{finish_reason: "stop", message: {content: nil, refusal: "No."}}]}.to_json
    expect_raises(Vintage::Invariants::Declined) { Vintage::Invariants::ChatCompletions.read(200, refused, "OpenAI") }
    cut = {choices: [{finish_reason: "length", message: {content: "{"}}]}.to_json
    expect_raises(Vintage::Invariants::Unusable, "cut off") { Vintage::Invariants::ChatCompletions.read(200, cut, "Grok") }
    expect_raises(Vintage::Invariants::Unusable) { Vintage::Invariants::ChatCompletions.read(200, %({"choices":[]}), "Grok") }
    expect_raises(Vintage::Invariants::Rejected, "Grok did not accept the key.") { Vintage::Invariants::ChatCompletions.read(401, "", "Grok") }
  end
end
