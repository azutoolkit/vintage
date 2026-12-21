require "../spec_helper"

private record Scene, organization : Organization, mchen : User, platform : Repository, billing : Repository,
  workshop : Vintage::Hosts::Workshop

# Two repositories. platform: src/retry.rb and config/secrets.rb; billing: lib/invoice.rb.
private def scene : Scene
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform", "billing"])
  platform = Fixtures.repository(organization, "platform")
  billing = Fixtures.repository(organization, "billing")
  workshop = Fixtures.workshop(platform)
  workshop.commit("main", "Start", {
    "src/retry.rb"      => "# Retries\ndef delay_for(attempt)\n  BASE * attempt\nend\n\nputs delay_for(2)\nputs DELAY_FOR\n",
    "config/secrets.rb" => "TOKEN_NAME = 'delay_for_tokens'\n",
    "docs/a <b>.md"     => "call delay_for <script>\n",
  })
  Fixtures.workshop(billing).commit("main", "Start", {"lib/invoice.rb" => "total = delay_for(1) + redelay_for\n"})
  Scene.new(organization, mchen, platform, billing, workshop)
end

private def member(organization : Organization, login : String) : User
  user = Fixtures.user(login)
  Membership.new(organization.id.not_nil!, user.github_id.not_nil!, login, Membership::MEMBER).save!
  user
end

private def hide_config(organization : Organization) : Nil
  Organization.where(id: organization.id.not_nil!).update_all(policy: "default:\n  approvals: 1\nvisibility:\n  - paths: [\"config/**\"]\n    teams: [security]\n")
end

private def run(scene : Scene, text : String, **options) : Vintage::Search::Answer
  targets = [scene.platform, scene.billing].map { |repository| Vintage::Search::Target.new(repository) }
  Vintage::Search::Code.run(Vintage::Search::Query.new(text, **options), targets, Vintage::Repositories::Visibility.everything)
end

private def paths(answer : Vintage::Search::Answer) : Array(String)
  answer.results.flat_map { |result| result.files.map { |file| "#{result.repository.name}:#{file.path}" } }.sort!
end

describe Vintage::Search::Code do
  it "finds text as written, with the line's number and the lines around it" do
    scene = scene()

    answer = run(scene, "delay_for(")

    paths(answer).should eq ["billing:lib/invoice.rb", "platform:src/retry.rb"]
    retry_file = answer.results.find!(&.repository.name.==("platform")).files.first
    retry_file.lines.map { |line| {line.number, line.match} }.should eq [{1, false}, {2, true}, {3, false}, {5, false}, {6, true}, {7, false}]
    retry_file.lines[1].text.should eq "def delay_for(attempt)"
    answer.matches.should eq 3
    answer.results.first.sha.size.should eq 40
  end

  it "follows the case, whole-word, expression and path switches" do
    scene = scene()

    paths(run(scene, "delay_for")).size.should eq 4
    run(scene, "delay_for").matches.should eq 6
    run(scene, "delay_for", match_case: true).matches.should eq 5
    paths(run(scene, "delay_for", word: true)).should_not contain "platform:config/secrets.rb"
    run(scene, "delay_for", word: true, match_case: true).matches.should eq 4
    run(scene, "delay_for\\([0-9]\\)", regex: true).matches.should eq 2
    # Without the switch the same text is only text.
    run(scene, "delay_for\\([0-9]\\)").matches.should eq 0
    paths(run(scene, "delay_for", path: "src/**")).should eq ["platform:src/retry.rb"]
  end

  it "refuses what cannot be searched, and never hands Git an option" do
    scene = scene()

    run(scene, "d").refusal.should contain "at least 2 characters"
    run(scene, "x" * 201).refusal.should contain "at most 200"
    run(scene, "delay_for(", regex: true).refusal.should eq "That is not a valid regular expression."
    run(scene, "delay_for", path: "--help").refusal.should contain "path filter"
    run(scene, "delay_for", path: ":(exclude)src").refusal.should contain "path filter"
    # A query that looks like an option is searched for as text.
    dashed = run(scene, "--help")
    dashed.refusal.should eq ""
    dashed.matches.should eq 0
    Vintage::Git::Mirror.for(scene.platform).grep("main", "delay_for").should be_empty
  end

  it "leaves out a hidden file without counting it, and says when there were more lines than it shows" do
    scene = scene()
    hide_config(scene.organization)
    ana = member(scene.organization, "ana")
    targets = [Vintage::Search::Target.new(scene.platform)]
    organization = Organization.find!(scene.organization.id.not_nil!)

    answer = Vintage::Search::Code.run(Vintage::Search::Query.new("delay_for"), targets, Vintage::Repositories::Visibility.for(organization, ana))
    paths(answer).should eq ["platform:docs/a <b>.md", "platform:src/retry.rb"]
    answer.matches.should eq 4

    files = (1..6).to_h { |n| {"many/#{n}.txt", (1..60).map { |line| "needle #{line}\n\n\n" }.join} }
    scene.workshop.commit("main", "Many", files)
    Repository.where(id: scene.platform.id.not_nil!).update_all(fetched_at: nil)
    many = Vintage::Search::Code.run(Vintage::Search::Query.new("needle"), [Vintage::Search::Target.new(Repository.find!(scene.platform.id.not_nil!))], Vintage::Repositories::Visibility.everything)
    # 50 lines a file, 200 for the repository.
    many.results.first.files.first.lines.count(&.match).should eq 50
    many.matches.should eq 200
    many.results.first.cut.should be_true
  end
end

describe Vintage::Search::Code, "a repository that cannot be fetched" do
  it "is tried once, says so, and no longer takes a place among the fetches of a search" do
    organization = Fixtures.organization("haunted", members: [Fixtures.user("mchen")], repositories: ["ghost"])
    ghost = Fixtures.repository(organization, "ghost")
    targets = [Vintage::Search::Target.new(ghost)]
    query = Vintage::Search::Query.new("delay_for")

    answer = Vintage::Search::Code.run(query, targets, Vintage::Repositories::Visibility.everything)
    answer.results.first.problem.should eq("This repository has not been fetched yet.")
    Repository.find!(ghost.id.not_nil!).fetch_error.should_not be_nil

    Repository.where(id: ghost.id.not_nil!).update_all(fetch_error: "kept")
    Vintage::Search::Code.run(query, [Vintage::Search::Target.new(Repository.find!(ghost.id.not_nil!))], Vintage::Repositories::Visibility.everything)
    Repository.find!(ghost.id.not_nil!).fetch_error.should eq("kept")
  end
end

describe "the search page" do
  it "shows matches from every repository the viewer reads, marked and escaped, and narrows by repository" do
    scene = scene()
    client = Web.signed_in_as(scene.mchen)

    empty = Web.get(client, "/acme/search")
    empty.status_code.should eq 200
    empty.body.should contain %(name="q")
    empty.body.should_not contain "search-summary"

    body = Web.get(client, "/acme/search?q=delay_for").body
    body.should contain "6 matching lines in 4 files"
    body.should contain "acme/platform"
    body.should contain "acme/billing"
    body.should contain %(def <span class="x">delay_for</span>(attempt))
    body.should contain %(call <span class="x">delay_for</span> &lt;script&gt;)
    body.should_not contain "<script>\n"
    body.should contain "a &lt;b&gt;.md"

    one = Web.get(client, "/acme/search?q=delay_for&repo=billing").body
    one.should contain "1 matching line in 1 file"
    one.should_not contain "retry.rb"
    Web.get(client, "/acme/search?q=delay_for&repo=nothing").body.should contain "Nothing found."
    Web.get(client, "/acme/search?q=d").body.should contain "at least 2 characters"
    Web.get(client, "/acme/search?q=delay_for(&regex=1").body.should contain "not a valid regular expression"
    Web.get(client, "/acme/search?q=DELAY_FOR&exact=1").body.should contain "1 matching line in 1 file"
  end

  it "never searches or names a repository the viewer cannot read, or a file hidden from them" do
    scene = scene()
    priya = member(scene.organization, "priya")
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), denied: ["priya"])

    denied = Web.get(Web.signed_in_as(priya), "/acme/search?q=delay_for").body
    denied.should contain "Nothing found."
    denied.should_not contain "platform"
    denied.should_not contain "invoice"
    Web.get(Web.signed_in_as(priya), "/acme/search?q=delay_for&repo=platform").body.should_not contain "retry.rb"

    Web.get(Web.signed_in_as(scene.mchen), "/acme/search?q=TOKEN_NAME").body.should contain "secrets.rb"
    hide_config(scene.organization)
    ana = member(scene.organization, "ana")
    hidden = Web.get(Web.signed_in_as(ana), "/acme/search?q=delay_for").body
    hidden.should contain "5 matching lines in 3 files"
    hidden.should_not contain "secrets.rb"
    hidden.should_not contain "TOKEN_NAME"
    Web.get(Web.signed_in_as(ana), "/acme/search?q=TOKEN_NAME").body.should contain "Nothing found."

    outsider = Fixtures.user("hank")
    Fixtures.organization("globex", members: [outsider])
    Web.get(Web.signed_in_as(outsider), "/acme/search?q=delay_for").status_code.should eq 404
  end

  it "searches a review's code as the change leaves it" do
    scene = scene()
    scene.workshop.commit("feature", "Rename", {"src/retry.rb" => "def wait_for(attempt)\n  BASE * attempt\nend\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(scene.platform, Fixtures.author(scene.mchen), "Rename delay", "feature", intent: "Rename.", why: "Clearer.").review
    client = Web.signed_in_as(scene.mchen)

    Web.get(client, "/acme/search?q=wait_for").body.should contain "Nothing found."
    inside = Web.get(client, "/acme/search?q=wait_for&review=#{review.number}").body
    inside.should contain "1 matching line in 1 file"
    inside.should contain %(def <span class="x">wait_for</span>(attempt))
    inside.should contain "V-1"
    Web.get(client, "/acme/reviews/#{review.number}").body.should contain %(href="/acme/search?review=#{review.number}")
  end

  it "slows down someone who searches too often" do
    scene = scene()
    client = Web.signed_in_as(scene.mchen)
    30.times { Vintage::Search::Code.wait("user:#{scene.mchen.id}") }

    Web.get(client, "/acme/search?q=delay_for").body.should contain "That is a lot of searches"
  end
end

describe "vintage_search_code" do
  it "searches only the agent's repositories, by the REST API and as a tool, with hidden files left out" do
    scene = scene()
    _agent, token = Fixtures.agent(scene.organization, scene.mchen, repositories: ["platform"])

    found = Web.client.get "/api/v1/search?query=delay_for", headers: Web.agent(token)
    found.status_code.should eq 200
    found.json["matches"].should eq 5
    found.json["repositories"].as_a.map(&.["repository"].as_s).should eq ["acme/platform"]
    found.json["repositories"][0]["files"].as_a.map(&.["path"].as_s).should contain "config/secrets.rb"
    line = found.json["repositories"][0]["files"].as_a.find!(&.["path"].==("src/retry.rb"))["lines"].as_a.find!(&.["match"].as_bool)
    line["line"].should eq 2
    line["text"].should eq "def delay_for(attempt)"

    Web.client.get("/api/v1/search?query=delay_for&repository=acme/billing", headers: Web.agent(token)).status_code.should eq 404
    Web.client.get("/api/v1/search?query=d", headers: Web.agent(token)).status_code.should eq 422
    Web.client.get("/api/v1/search?query=delay_for", headers: Web.agent(nil)).status_code.should eq 401

    called = Web.client.post "/mcp", headers: Web.agent(token), json: {"jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
                                                                       "params" => {"name" => "vintage_search_code", "arguments" => {"query" => "DELAY_FOR", "match_case" => true, "path" => "src/**"}}}
    called.json["result"]["structuredContent"]["matches"].should eq 1

    # The agent sees what its supervisor sees: a member outside the team loses the hidden file.
    hide_config(scene.organization)
    ana = member(scene.organization, "ana")
    _other, limited = Fixtures.agent(Organization.find!(scene.organization.id.not_nil!), ana, name: "docs-bot", repositories: ["platform"])
    narrowed = Web.client.get "/api/v1/search?query=delay_for", headers: Web.agent(limited)
    narrowed.json["matches"].should eq 4
    narrowed.body.should_not contain "secrets.rb"
  end
end
