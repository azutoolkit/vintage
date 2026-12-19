require "../spec_helper"

private def setup
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform", "billing"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  {mchen, organization, repository, workshop}
end

private def open_review(repository, user, workshop, branch = "feature", title = "Spell out five")
  workshop.commit(branch, "Change", {"src/app.rb" => "line 1\nline two\n", "docs/notes.md" => "notes\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(user), title, branch,
    intent: "Line 2 reads as a word.", why: "The style guide asks for it.").review
end

describe "review workspace" do
  it "shows what the change is for and its diff" do
    mchen, organization, repository, workshop = setup
    review = open_review(repository, mchen, workshop)

    page = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}")

    page.status_code.should eq 200
    page.body.should contain "Spell out five"
    page.body.should contain "V-1"
    page.body.should contain "acme/platform"
    page.body.should contain "Line 2 reads as a word."
    page.body.should contain "The style guide asks for it."
    page.body.should contain %(<span class="t">line two</span>)
    page.body.should contain "notes.md"
    page.body.should contain "feature → main"
    page.body.should_not contain "http-equiv"
  end

  it "escapes everything that comes from the repository and the author" do
    mchen, organization, repository, workshop = setup
    workshop.commit("xss", "Change", {
      "<img src=x onerror=alert(1)>.html" => "<script>alert('code')</script>\n",
      "src/app.rb"                        => "def a # </span><script>alert(2)</script>\n  1\nend\n",
    }, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "<b>Title</b>", "xss",
      intent: "<script>alert('intent')</script>", why: "<i>why</i>").review

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body

    body.should_not contain "<script>alert"
    body.should_not contain "<img src=x"
    body.should_not contain "<b>Title</b>"
    body.should_not contain "<i>why</i>"
    body.should contain "&lt;script&gt;alert(&#39;code&#39;)&lt;/script&gt;"
    body.should contain "&lt;b&gt;Title&lt;/b&gt;"
  end

  it "switches between revisions and shows what changed in between" do
    mchen, organization, repository, workshop = setup
    review = open_review(repository, mchen, workshop)
    workshop.commit("feature", "Again", {"src/app.rb" => "line 1\nline two\nline three\n"})
    client = Web.signed_in_as(mchen)

    added = Web.post(client, "/acme/reviews/#{review.number}/revisions")
    added.status_code.should eq 303
    added.location.should eq "/acme/reviews/1?rev=2"

    latest = Web.get(client, "/acme/reviews/1")
    latest.body.should contain "line three"
    latest.body.should contain "v1 → v2"

    first = Web.get(client, "/acme/reviews/1?rev=1")
    first.body.should_not contain "line three"
    first.body.should contain "v2 is the latest revision"

    between = Web.get(client, "/acme/reviews/1?from=1&rev=2")
    between.status_code.should eq 200
    between.body.should contain "Everything else is as it was in v1"
    between.body.should contain %(<span class="t">line three</span>)
    between.body.should_not contain "notes.md"

    Web.get(client, "/acme/reviews/1?from=2&rev=1").body.should_not contain "Everything else is as it was"
    Web.get(client, "/acme/reviews/1?rev=99&from=abc&file=zzz").status_code.should eq 200
  end

  it "says so when a revision could not be read, and reads it again on request" do
    mchen, organization, repository, workshop = setup
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Not pushed yet", "late").review
    client = Web.signed_in_as(mchen)

    failed = Web.get(client, "/acme/reviews/#{review.number}")
    failed.body.should contain "v1 could not be read"
    failed.body.should contain "Push it first"

    workshop.commit("late", "Pushed", {"a.txt" => "now here\n"}, from: "main")
    retried = Web.post(client, "/acme/reviews/#{review.number}/revisions/1/retry")
    retried.status_code.should eq 303
    Web.get(client, "/acme/reviews/#{review.number}").body.should contain "now here"
    Web.post(client, "/acme/reviews/#{review.number}/revisions/7/retry").status_code.should eq 404
  end

  it "refreshes by itself while a revision is being read" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature", "Change", {"a.txt" => "a\n"}, from: "main")
    Vintage::Background.inline = false
    review = Review.new(organization.id.not_nil!, repository.id.not_nil!, 1, "Waiting", "mchen", "main")
    review.revision_count = 1
    review.save!
    Revision.new(review.id.not_nil!, 1, "feature", "mchen").save!

    page = Web.get(Web.signed_in_as(mchen), "/acme/reviews/1")

    page.body.should contain "Reading v1 from Git"
    page.body.should contain %(<meta http-equiv="refresh" content="4">)
  end

  it "shows one file alone when asked, and links past the page's budget" do
    mchen, organization, repository, workshop = setup
    big = (1..2_500).map { |n| "row #{n}" }.join("\n") + "\n"
    workshop.commit("big", "Two big files", {"one.txt" => big, "two.txt" => big}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Big", "big").review
    files = RevisionFile.order(position: :asc).all
    client = Web.signed_in_as(mchen)

    page = Web.get(client, "/acme/reviews/#{review.number}")
    page.body.should contain "row 2500"
    page.body.should contain "Show this file"
    page.body.scan("row 2500").size.should eq 1

    alone = Web.get(client, "/acme/reviews/#{review.number}?rev=1&file=#{files.last.id}")
    alone.body.should contain "Showing one file of v1"
    alone.body.should contain "row 2500"
    alone.body.should_not contain "one.txt"
  end

  it "is hidden from people outside the organization and from members who cannot read the repository" do
    mchen, organization, repository, workshop = setup
    review = open_review(repository, mchen, workshop, title: "Secret plans")
    outsider = Fixtures.user("hank")
    Fixtures.organization("globex", members: [outsider])
    priya = Fixtures.user("priya")
    Membership.new(organization.id.not_nil!, priya.github_id.not_nil!, "priya", Membership::MEMBER).save!
    host = Vintage::Hosts.current.as(Vintage::Hosts::Local)
    Vintage::Hosts.current = DenyingHost.new(host, denied: ["priya"])

    stranger = Web.signed_in_as(outsider)
    Web.get(stranger, "/acme/reviews/1").status_code.should eq 404
    Web.get(stranger, "/globex/reviews/1").status_code.should eq 404
    Web.post(stranger, "/acme/reviews/1/revisions").status_code.should eq 404

    member = Web.signed_in_as(priya)
    hidden = Web.get(member, "/acme/reviews/1")
    hidden.status_code.should eq 404
    hidden.body.should_not contain "Secret plans"
    Web.post(member, "/acme/reviews/1/revisions").status_code.should eq 404
    Web.post(member, "/acme/reviews/1/revisions/1/retry").status_code.should eq 404
    inbox = Web.get(member, "/acme/inbox")
    inbox.status_code.should eq 200
    inbox.body.should_not contain "Secret plans"
    Web.get(member, "/acme/reviews/new").body.should_not contain "acme/platform"
    refused = Web.post(member, "/acme/reviews", {"repository" => "platform", "head" => "feature", "title" => "Sneak"})
    refused.status_code.should eq 303
    Review.count.should eq 1

    Web.get(Web.signed_in_as(mchen), "/acme/reviews/1").status_code.should eq 200
    Web.get(Web.client, "/acme/reviews/1").status_code.should eq 303
  end

  it "lets every member read a public repository's reviews" do
    mchen, organization, repository, workshop = setup
    review = open_review(repository, mchen, workshop, title: "Open work")
    Repository.where(id: repository.id.not_nil!).update_all(visibility: "public")
    priya = Fixtures.user("priya")
    Membership.new(organization.id.not_nil!, priya.github_id.not_nil!, "priya", Membership::MEMBER).save!
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), denied: ["priya"])

    Web.get(Web.signed_in_as(priya), "/acme/reviews/1").status_code.should eq 200
  end
end

describe "opening a review" do
  it "takes the form, reads the branch and lands on the review" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature/x", "Change", {"a.txt" => "a\n"}, from: "main")
    client = Web.signed_in_as(mchen)

    form = Web.get(client, "/acme/reviews/new")
    form.status_code.should eq 200
    form.body.should contain "acme/platform"
    form.body.should contain "acme/billing"

    created = Web.post(client, "/acme/reviews", {
      "repository" => "platform", "head" => "feature/x", "title" => "Add a", "intent" => "Adds a.", "why" => "Needed.",
    })
    created.status_code.should eq 303
    created.location.should eq "/acme/reviews/1"
    Web.get(client, "/acme/reviews/1").body.should contain "Adds a."
  end

  it "sends a refused form back with a reason and what was typed" do
    mchen, organization, repository, workshop = setup
    client = Web.signed_in_as(mchen)

    refused = Web.post(client, "/acme/reviews", {"repository" => "platform", "head" => "a..b", "title" => "Odd branch"})
    refused.status_code.should eq 303
    refused.location.not_nil!.should start_with "/acme/reviews/new?"
    back = Web.get(client, refused.location.not_nil!)
    back.body.should contain "is not a branch name or a commit id"
    back.body.should contain %(value="Odd branch")

    unknown = Web.post(client, "/acme/reviews", {"repository" => "nope", "head" => "x", "title" => "T"})
    Web.get(client, unknown.location.not_nil!).body.should contain "Choose one of acme"
    Review.count.should eq 0
  end
end

describe "inbox" do
  it "lists open reviews across repositories and narrows to one" do
    mchen, organization, repository, workshop = setup
    billing = Fixtures.repository(organization, "billing")
    open_review(repository, mchen, workshop, title: "Platform change")
    open_review(billing, mchen, Fixtures.seeded(billing), title: "Billing change")
    closed = open_review(repository, mchen, workshop, branch: "other", title: "Closed change")
    Review.find!(closed.id).update!(status: Review::CLOSED)
    client = Web.signed_in_as(mchen)

    all = Web.get(client, "/acme/inbox")
    all.body.should contain "Platform change"
    all.body.should contain "Billing change"
    all.body.should_not contain "Closed change"
    all.body.should contain %(<span class="count">2</span>)

    one = Web.get(client, "/acme/inbox?repository=billing")
    one.body.should contain "Billing change"
    one.body.should_not contain "Platform change"

    Web.get(client, "/acme/inbox?repository=nothing-here").body.should contain "No open reviews in nothing-here"
  end
end
