require "../spec_helper"

private LIVE_PARTS = %w[journey working part-overview part-diff part-activity brief rail threads bar drawer]

private record Desk, organization : Organization, mchen : User, ben : User, agent : Agent, token : String,
  repository : Repository, workshop : Vintage::Hosts::Workshop, review : Review

# mchen's agent opens a change of src/app.rb; ben is a member who can review it.
private def desk(claims : String = "", landing : Bool = false) : Desk
  mchen = Fixtures.user("mchen")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [mchen, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = landing
  repository.save!
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => app(6, "line six"), "README.md" => "# App\n\nA small, kind service.\n"}, from: "main")
  agent, token = Fixtures.agent(organization, mchen)
  review = Vintage::Reviews::Submit.new.open(repository, Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id),
    "Spell out six", "work", intent: "Line 6 reads as a word.", claims: Vintage::Reviews::Claims.parse(claims)).review
  Desk.new(organization, mchen, ben, agent, token, repository, workshop, review)
end

private def app(line : Int32, text : String) : String
  (1..12).map { |n| n == line ? text : "line #{n}" }.join("\n") + "\n"
end

private def shown(body : String) : String
  body.match!(/class="review" data-shows="([a-z]+)"/)[1]
end

private def current(body : String) : String
  body.match!(/data-part="([a-z]+)"[^>]* aria-current="page"/)[1]
end

describe "the parts of a review page" do
  it "opens the part the address asks for, and the diff when the address can only mean the diff" do
    desk = desk()
    client = Web.signed_in_as(desk.ben)
    file = RevisionFile.find_by!(path: "src/app.rb")
    {
      "" => "overview", "?tab=overview" => "overview", "?tab=diff" => "diff", "?tab=activity" => "activity",
      "?tab=nonsense" => "overview", "?rev=1" => "overview", "?file=#{file.id}" => "diff", "?blame=#{file.id}" => "diff",
      "?view=split" => "diff", "?rev=1&tab=activity" => "activity",
    }.each do |query, part|
      body = Web.get(client, "/acme/reviews/1#{query}").body
      shown(body).should eq part
      current(body).should eq part
    end
  end

  it "renders every part and every live part whichever one is in front" do
    desk = desk()
    client = Web.signed_in_as(desk.ben)
    ["", "?tab=diff", "?tab=activity"].each do |query|
      body = Web.get(client, "/acme/reviews/1#{query}").body
      %w[overview diff activity].each { |part| body.should contain %(data-panel="#{part}") }
      LIVE_PARTS.each { |name| body.scan(%(data-live="#{name}")).size.should eq 1 }
      # What notifications, Slack and bookmarks link to is on the page without a script having to fetch it.
      body.should contain %(id="approval")
      body.should contain %(id="threads")
      body.should match(/ id="f\d+-R6">/)
    end
  end

  it "keeps the part when another revision is chosen, and compares in the diff" do
    desk = desk()
    client = Web.signed_in_as(desk.ben)
    desk.workshop.commit("work", "Again", {"src/app.rb" => app(6, "line VI")})
    Web.post(client, "/acme/reviews/1/revisions")

    body = Web.get(client, "/acme/reviews/1?tab=activity").body
    body.should contain %(href="/acme/reviews/1?rev=1&amp;tab=activity")
    shown(Web.get(client, "/acme/reviews/1?from=1&rev=2").body).should eq "diff"
  end
end

describe "where a change stands" do
  it "says how far it is and the one thing to do next, for this viewer" do
    desk = desk()
    page = Web.get(Web.signed_in_as(desk.ben), "/acme/reviews/1").body
    page.should contain %(<li class="journey-step done"><a href="#intent"><span class="mark" aria-hidden="true"></span>Described</a></li>)
    page.should contain %(<li class="journey-step now"><a href="#approval"><span class="mark" aria-hidden="true"></span>Needs 1 approval</a></li>)
    # The strip leads to the diff; it never approves.
    strip = page[page.index!(%(data-live="journey"))...page.index!(%(class="review-notes"))]
    strip.should contain %(tab=diff#risk-1" data-command="Review 1 logic hunk">Review 1 logic hunk<)
    strip.should_not contain "<form"
    strip.should_not contain "Proved"

    Web.post(Web.signed_in_as(desk.ben), "/acme/reviews/1/approvals", {"revision" => "1"})
    after = Web.get(Web.signed_in_as(desk.ben), "/acme/reviews/1").body
    after.should contain %(<li class="journey-step done"><a href="#approval"><span class="mark" aria-hidden="true"></span>Approved</a></li>)
  end

  it "does not count a check that never ran among what was checked" do
    desk = desk()
    page = Web.get(Web.signed_in_as(desk.ben), "/acme/reviews/1").body
    settled = page[page.index!(%(id="settled"))...page.index!("</summary>", page.index!(%(id="settled")))]
    settled.should contain "Matches its description"
    settled.should_not contain "Proved"
    settled.should_not contain "nvariant"
  end
end

describe "claims beside the code" do
  it "says a claim above the line it names, escaped, in both layouts, and never that it holds" do
    desk = desk("Six is <b>spelled</b> out src/app.rb:6\nNothing else changes")
    client = Web.signed_in_as(desk.ben)
    ["?tab=diff&view=unified", "?tab=diff&view=split"].each do |query|
      body = Web.get(client, "/acme/reviews/1#{query}").body
      note = body.index!(%(<div class="claim-note"><span class="cap">Claim</span><span>Six is &lt;b&gt;spelled&lt;/b&gt; out</span></div>))
      line = body.index!(/ id="f\d+-R6">/)
      (note < line).should be_true
      # Nothing but the row itself (and its old half) between the claim and its line.
      body[note...line].scan("diff-line").size.should be <= 2
      body.should_not contain "<b>spelled</b>"
    end
    body = Web.get(client, "/acme/reviews/1").body
    body.should contain %(<span class="pill changed")
    body.should contain %(<span class="pill unanchored")
    body.should_not match(/[Vv]erified/)
  end

  it "keeps a claim about a hidden file out of the page" do
    desk = desk("The rates are right billing/rates.rb:2\nSix is spelled out src/app.rb:6")
    desk.workshop.commit("work", "Rates", {"billing/rates.rb" => "def rates\n  42\nend\n"})
    Web.post(Web.signed_in_as(desk.mchen), "/acme/reviews/1/revisions")
    Organization.where(id: desk.organization.id.not_nil!).update_all(policy: "visibility:\n  - paths: [\"billing/**\"]\n    teams: [finance]\n")

    body = Web.get(Web.signed_in_as(desk.ben), "/acme/reviews/1?tab=diff").body
    body.should contain "Six is spelled out"
    body.should_not contain "rates.rb"
    body.scan(%(class="claim-note")).size.should eq 1
  end
end

describe "approving from the bar" do
  it "sends one click for a change that is what it says, and to the acknowledgement for one that is not" do
    desk = desk()
    client = Web.signed_in_as(desk.ben)
    page = Web.get(client, "/acme/reviews/1?tab=diff").body
    bar = page[page.index!(%(data-live="bar"))..]
    bar.should contain %(action="/acme/reviews/1/approvals")

    desk.workshop.commit("typo", "Typo", {"README.md" => "# App\n\nA smal service.\n", "src/auth/login.rb" => "def login\n  check(password)\nend\n"}, from: "main")
    Vintage::Reviews::Submit.new.open(desk.repository, Fixtures.author(desk.mchen), "Fix typo in README", "typo")
    flagged = Web.get(client, "/acme/reviews/2?tab=diff").body
    bar = flagged[flagged.index!(%(data-live="bar"))...flagged.index!(%(id="drawer"))]
    bar.should contain %(<a class="btn caution" href="#approval">Approve despite mismatch</a>)
    bar.should_not contain "<form"

    Web.post(client, "/acme/reviews/2/approvals", {"revision" => "1"})
    Approval.count.should eq 0
  end
end

describe "catching up on a review" do
  it "offers what the agent answered, against the revision the viewer read" do
    desk = desk()
    client = Web.signed_in_as(desk.mchen)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Use VI", "mode" => "instruct"})
    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "#{desk.agent.name} has 1 instruction waiting."
    page.should_not contain %(id="since")

    desk.workshop.commit("work", "Again", {"src/app.rb" => app(6, "line VI")})
    task = AgentTask.first!
    operations = Vintage::Agents::Operations.new(desk.agent)
    operations.submit("acme/platform", "work", review: 1, answers: [task.id.not_nil!])

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain %(id="since")
    page.should contain "answered 1 instruction in v2"
    page.should contain %(href="/acme/reviews/1?from=1&amp;rev=2)
    page.should_not contain "instruction waiting"

    # Gone once the viewer said something about v2.
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "2"})
    Web.get(client, "/acme/reviews/1").body.should_not contain %(id="since")
  end

  it "tells someone who reviewed v1 that it changed since, and says nothing to someone who did not" do
    desk = desk()
    Web.post(Web.signed_in_as(desk.ben), "/acme/reviews/1/approvals", {"revision" => "1"})
    desk.workshop.commit("work", "Again", {"src/app.rb" => app(6, "line VI")})
    Web.post(Web.signed_in_as(desk.mchen), "/acme/reviews/1/revisions")

    Web.get(Web.signed_in_as(desk.ben), "/acme/reviews/1").body.should contain "after you last reviewed it, at v1"
    Web.get(Web.signed_in_as(desk.mchen), "/acme/reviews/1").body.should_not contain %(id="since")
  end
end

describe "the activity of a review" do
  it "puts threads among what happened, in order, with counts to filter by" do
    desk = desk()
    client = Web.signed_in_as(desk.ben)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Why six?"})
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "1"})
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Please use VI", "mode" => "instruct"})
    first = ReviewThread.order(id: :asc).first!
    Web.post(client, "/acme/reviews/1/threads/#{first.id}/resolve")

    page = Web.get(client, "/acme/reviews/1?tab=activity").body
    log = page[page.index!(%(class="timeline"))..]
    places = ["opened this review", "Why six?", "approved v1", "Please use VI"].map { |text| log.index!(text) }
    places.should eq places.sort
    page.should contain %(<span>Open <span class="count">1</span></span>)
    page.should contain %(<span>Instructions <span class="count">1</span></span>)
    page.should contain %(<span>Resolved <span class="count">1</span></span>)
  end

  it "takes back what the agent has not answered, for someone with write access only" do
    desk = desk()
    client = Web.signed_in_as(desk.mchen)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Use VI", "mode" => "instruct"})
    Web.get(client, "/acme/reviews/1").body.should contain %(action="/acme/reviews/1/instructions/recall")

    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ben"])
    Azu.cache.clear
    Web.post(Web.signed_in_as(desk.ben), "/acme/reviews/1/instructions/recall")
    AgentTask.first!.live?.should be_true
    stranger = Fixtures.user("stranger")
    Web.post(Web.signed_in_as(stranger), "/acme/reviews/1/instructions/recall").status_code.should eq 404

    response = Web.post(Web.signed_in_as(desk.mchen), "/acme/reviews/1/instructions/recall")
    response.status_code.should eq 303
    response.location.should eq "/acme/reviews/1?tab=activity"
    AgentTask.first!.live?.should be_false
    Web.get(client, "/acme/reviews/1").body.should contain "Took back 1 instruction."
  end
end
