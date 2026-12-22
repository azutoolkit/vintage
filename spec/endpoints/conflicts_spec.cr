require "../spec_helper"
require "../../src/cli/runner"
require "openssl/hmac"

private def app(six : String) : String
  (1..12).map { |n| n == 6 ? six : "line #{n}" }.join("\n") + "\n"
end

# V-1 of acme/platform changes a line that main then changes too.
private def conflicting(policy : String? = nil) : {Organization, User, Repository}
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  organization.policy = policy
  organization.save!
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("six", "Spell out six", {"src/app.rb" => app("line six")} of String => String?, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Spell out six", "six")
  workshop.commit("main", "Six in Spanish", {"src/app.rb" => app("line seis")} of String => String?)
  {organization, ben, repository}
end

# The local host, on which everybody may read and nobody may write.
private class Reader < Vintage::Hosts::Host
  def initialize(@host : Vintage::Hosts::Host)
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    Vintage::GitHub::Permission::Read
  end
end

private def fields(page : String) : Hash(String, String)
  %w[head target].to_h { |name| {name, page.match!(/name="#{name}" value="([0-9a-f]{40})"/)[1]} }
end

private def key(page : String) : String
  page.match!(/name="choice-([0-9a-f]+-1)"/)[1]
end

describe "a review that conflicts" do
  it "says so on its page and in the inbox, for a push GitHub told about" do
    _organization, ben, repository = conflicting
    client = Web.signed_in_as(ben)
    Web.get(client, "/acme/reviews/1").body.should_not contain "Does not merge"

    Fixtures.app
    body = {ref: "refs/heads/main", after: Fixtures.workshop(repository).tip("main"), repository: {id: repository.github_id}}.to_json
    signature = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "hook-secret", body)}"
    Vintage::Webhooks::Receive.call(body, signature, Random::Secure.hex(8), "push")

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Does not merge"
    page.should contain %(title="src/app.rb")
    Web.get(client, "/acme/inbox").body.should contain "Conflicts with main"
  end

  it "does not name a file the viewer may not see" do
    _organization, ben, repository = conflicting("visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    page = Web.get(Web.signed_in_as(ben), "/acme/reviews/1").body
    page.should contain "Does not merge"
    page.should_not contain "src/app.rb"
    page.should contain "1 file is hidden by the organization"
  end

  it "shows both sides, escaped, with who wrote main's and how to resolve it" do
    _organization, ben, repository = conflicting
    Fixtures.workshop(repository).commit("main", "Six <b>in</b> Spanish", {"src/app.rb" => app("<i>seis</i>")} of String => String?)
    client = Web.signed_in_as(ben)
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    Web.get(client, "/acme/reviews/1").body.should contain %(href="/acme/reviews/1/conflicts")

    page = Web.get(client, "/acme/reviews/1/conflicts")
    page.status_code.should eq 200
    body = page.body
    body.should contain "Conflict 1 of 1"
    body.should contain "&lt;i&gt;seis&lt;/i&gt;"
    body.should contain "Six &lt;b&gt;in&lt;/b&gt; Spanish"
    body.should_not contain "<i>seis"
    body.should_not contain "&lt;section"
    body.should contain "Line 6"
    body.should contain "git merge origin/main"
    body.should contain "git switch six"
  end

  it "says nothing about the contents of a hidden file, or what a hidden path is called" do
    _organization, ben, repository = conflicting("visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    body = Web.get(Web.signed_in_as(ben), "/acme/reviews/1/conflicts").body
    body.should contain "1 file is hidden by the organization"
    body.should_not contain "src/app.rb"
    body.should_not contain "line seis"
    body.should_not contain "nothing to resolve"
  end

  it "is not there for someone outside the organization" do
    conflicting
    Web.get(Web.signed_in_as(Fixtures.user("eve")), "/acme/reviews/1/conflicts").status_code.should eq 404
    Web.html("/acme/reviews/1/conflicts").status_code.should_not eq 200
  end

  it "quotes a branch name a shell would read as more than a name" do
    _organization, ben, repository = conflicting
    workshop = Fixtures.workshop(repository)
    workshop.commit("six;$(reboot)", "Six again", {"src/app.rb" => app("line VI")} of String => String?, from: "six")
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ben), "Six again", "six;$(reboot)")
    Web.get(Web.signed_in_as(ben), "/acme/reviews/2/conflicts").body.should contain "git switch &#39;six;$(reboot)&#39;"
  end

  it "takes the answers, shows what they make and commits them" do
    _organization, ben, repository = conflicting
    workshop = Fixtures.workshop(repository)
    head = workshop.tip("six")
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should contain "1 of 1 conflict is undecided"
    page.should_not contain "Commit the resolution"
    form = fields(page)
    key = key(page)

    # Committing what was never previewed shows it first.
    edited = form.merge({"choice-#{key}" => "edit", "lines-#{key}" => "line <i>seis</i>\r\nline six"})
    Web.post(client, "/acme/reviews/1/conflicts/commit", edited).status_code.should eq 303
    workshop.tip("six").should eq head
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should contain "You changed an answer since the preview."
    page.should contain "Commit the resolution"
    page.should contain "line &lt;i&gt;seis&lt;/i&gt;"
    page.should_not contain "<i>seis"
    page.should contain "someone else has to approve this review"

    # Nobody else sees a draft.
    Web.get(Web.signed_in_as(User.find_by!(login: "ana")), "/acme/reviews/1/conflicts").body.should contain "Undecided"

    client = Web.signed_in_as(ben)
    done = Web.post(client, "/acme/reviews/1/conflicts/commit", edited)
    done.location.should eq "/acme/reviews/1"
    workshop.tip("six").should_not eq head
    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Conflicts resolved by ben: 1 edited"
    page.should contain Vintage::Reviews::Approve::TYPED
    page.should_not contain "Does not merge"
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "2"})
    Web.post(client, "/acme/inbox/approvals", {"reviews" => "1:2"})
    Approval.count.should eq 0
  end

  it "ignores answers to conflicts the review does not have" do
    _organization, ben, repository = conflicting
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    form = fields(Web.get(client, "/acme/reviews/1/conflicts").body)
    Web.post(client, "/acme/reviews/1/conflicts", form.merge({"choice-src/app.rb" => "edit", "lines-src/app.rb" => "mine", "choice-" => "main"}))
    ConflictResolution.count.should eq 0
    head = Fixtures.workshop(repository).tip("six")
    Web.post(client, "/acme/reviews/1/conflicts/commit", form)
    Web.get(client, "/acme/reviews/1/conflicts").body.should contain "1 conflict is still undecided."
    Fixtures.workshop(repository).tip("six").should eq head
  end

  it "takes no answers without write access, from outside, without the token or for a hidden file" do
    organization, ben, repository = conflicting
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    form = fields(page).merge({"choice-#{key(page)}" => "main"})
    workshop = Fixtures.workshop(repository)
    head = workshop.tip("six")
    paths = ["/acme/reviews/1/conflicts", "/acme/reviews/1/conflicts/commit"]

    paths.each { |path| client.post(path, headers: Web::HTML.merge({"X-CSRF-TOKEN" => "forged"}), form: form).status_code.should eq 403 }
    outside = Web.signed_in_as(Fixtures.user("eve"))
    paths.each { |path| Web.post(outside, path, form).status_code.should eq 404 }

    Organization.where(id: organization.id.not_nil!).update_all(policy: "visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    client = Web.signed_in_as(ben)
    paths.each { |path| Web.post(client, path, form).status_code.should eq 303 }
    Web.get(client, "/acme/reviews/1/conflicts").body.should_not contain %(name="choice-)

    Organization.where(id: organization.id.not_nil!).update_all(policy: nil)
    Vintage::Hosts.current = Reader.new(Vintage::Hosts.current)
    Azu.cache.clear
    client = Web.signed_in_as(ben)
    paths.each { |path| Web.post(client, path, form).status_code.should eq 303 }
    ConflictResolution.count.should eq 0
    workshop.tip("six").should eq head
  end

  it "shows a model's proposal beside the choices, escaped and not chosen, and takes it as lines the person wrote" do
    organization, ben, repository = conflicting
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should_not contain "Suggest a resolution"
    form = fields(page)
    key = key(page)
    Web.post(client, "/acme/reviews/1/conflicts/suggest", form)
    ModelRecorder.asked.should be_empty

    Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", "sk-spec-0123456789abcdefNOTREAL")
    Repository.where(id: repository.id.not_nil!).update_all(model_check: true)
    ModelRecorder.text = {resolutions: [{conflict: 1, lines: "line <i>both</i>\n", reason: "Keeps <b>both</b>."}]}.to_json
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    # Enter presses the form's first button, which must not be the one that sends code out.
    page.index!(">Suggest a resolution</button>").should be > page.index!(">Preview</button>")
    Web.post(client, "/acme/reviews/1/conflicts/suggest", form.merge({"choice-#{key}" => "main"})).status_code.should eq 303

    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should contain "recorded-model proposed lines for 1 of 1 conflict"
    page.should contain "Keeps &lt;b&gt;both&lt;/b&gt;."
    page.should_not contain "<i>both"
    page.should match /value="suggested"><span>Use the model/
    page.should match /value="main" checked/

    Web.post(client, "/acme/reviews/1/conflicts", form.merge({"choice-#{key}" => "suggested"}))
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should match /value="edit" checked/
    page.should contain "someone else has to approve this review"
    Web.post(client, "/acme/reviews/1/conflicts/commit", form.merge({"choice-#{key}" => "suggested"}))
    Fixtures.workshop(repository).tip("six").should_not eq form["head"]
    Web.get(client, "/acme/reviews/1").body.should contain Vintage::Reviews::Approve::TYPED
  end

  it "does not take what a rule filled in for a decision when the model is asked" do
    organization, ben, repository = conflicting
    Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", "sk-spec-0123456789abcdefNOTREAL")
    Repository.where(id: repository.id.not_nil!).update_all(model_check: true)
    Fixtures.workshop(repository).commit("main", "Only spaces", {"src/app.rb" => app("line   6")} of String => String?)
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    page = Web.get(client, "/acme/reviews/1/conflicts").body
    page.should contain "Filled in by a rule"
    Web.post(client, "/acme/reviews/1/conflicts/suggest", fields(page).merge({"choice-#{key(page)}" => "change"}))
    ModelRecorder.asked.size.should eq 1
    ConflictResolution.count.should eq 0
  end

  it "asks no model for someone who may not write, or without the token" do
    organization, ben, repository = conflicting
    Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", "sk-spec-0123456789abcdefNOTREAL")
    Repository.where(id: repository.id.not_nil!).update_all(model_check: true)
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    client = Web.signed_in_as(ben)
    form = fields(Web.get(client, "/acme/reviews/1/conflicts").body)
    path = "/acme/reviews/1/conflicts/suggest"
    client.post(path, headers: Web::HTML.merge({"X-CSRF-TOKEN" => "forged"}), form: form).status_code.should eq 403
    Web.post(Web.signed_in_as(Fixtures.user("eve")), path, form).status_code.should eq 404
    Vintage::Hosts.current = Reader.new(Vintage::Hosts.current)
    Azu.cache.clear
    client = Web.signed_in_as(ben)
    Web.post(client, path, form)
    Web.get(client, "/acme/reviews/1/conflicts").body.should_not contain "Suggest a resolution"
    ModelRecorder.asked.should be_empty
  end

  it "tells an agent both sides and where the target branch's came from, over the API and as a tool" do
    organization, ben, repository = conflicting
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    _agent, token = Fixtures.agent(organization, ben)
    answer = Web.client.get "/api/v1/reviews/1/conflicts", headers: Web.agent(token)
    answer.status_code.should eq 200
    answer.json["merges"].as_bool.should be_false
    answer.json["target_sha"].should eq Fixtures.workshop(repository).tip("main")
    file = answer.json["files"][0]
    file["path"].should eq "src/app.rb"
    conflict = file["conflicts"][0]
    [conflict["before"], conflict["target_line"], conflict["exact"]].should eq ["line 6\n", 6, true]
    conflict["sources"][0]["commit"].should eq Fixtures.workshop(repository).tip("main")

    called = Web.client.post "/mcp", headers: Web.agent(token),
      json: {"jsonrpc" => "2.0", "id" => 1, "method" => "tools/call", "params" => {"name" => "vintage_get_conflicts", "arguments" => {"review" => "V-1"}}}
    called.json["result"]["structuredContent"].should eq answer.json

    printed = IO::Memory.new
    Vintage::Cli::Render.show("conflicts", answer.json, printed, IO::Memory.new)
    printed.to_s.should contain "-- on main (line 6)\n"

    Organization.where(id: organization.id.not_nil!).update_all(policy: "visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    hidden = Web.client.get "/api/v1/reviews/1/conflicts", headers: Web.agent(token)
    hidden.body.should_not contain "src/app.rb"
    hidden.json["hidden"].should eq 1

    other = Fixtures.organization("other", members: [ben], repositories: ["elsewhere"])
    _agent, foreign = Fixtures.agent(other, ben, "outsider")
    (Web.client.get "/api/v1/reviews/1/conflicts", headers: Web.agent(foreign)).status_code.should eq 404
  end
end
