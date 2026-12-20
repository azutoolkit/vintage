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

private def risky_review(repository, user, workshop, claims = "")
  workshop.commit("risky", "Change", {
    "src/auth/login.rb" => "def login\n  check(password)\nend\n",
    "src/app.rb"        => "line 1\nline two\n",
    "docs/notes.md"     => "notes, rewritten\n",
    "spec/app_spec.rb"  => "it { }\n",
  }, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(user), "Check passwords at login", "risky",
    intent: "Login checks the password.", claims: Vintage::Reviews::Claims.parse(claims)).review
end

describe "risk on the review page" do
  it "rates the revision, puts the riskiest files first and closes the mechanical ones" do
    mchen, organization, repository, workshop = setup
    review = risky_review(repository, mchen, workshop)

    revision = Revision.find_by!(review_id: review.id.not_nil!)
    revision.risk.should eq "high"
    revision.tags.should eq "security_sensitive,internal_logic,test_only,comments_only"
    revision.note.should eq "Security-sensitive change in login.rb"
    revision.risky_hunks.should eq 1

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    body.should contain "High risk"
    body.should contain %(<span class="tag hi">Security sensitive</span>)
    body.should contain "Read closely"
    body.should contain "Mechanical"
    login = body.index!(%(<span class="strong">login.rb</span>))
    app = body.index!(%(<span class="strong">app.rb</span>))
    notes = body.index!(%(<span class="strong">notes.md</span>))
    (login < app < notes).should be_true
    body.scan(/<details class="panel file" id="f\d+" data-path="[^"]+" open>/).size.should eq 2
    body.scan(/<details class="panel file" id="f\d+" data-path="[^"]+">/).size.should eq 2
    body.should contain "Tests only"
  end

  it "steps through the risky hunks without JavaScript" do
    mchen, organization, repository, workshop = setup
    review = risky_review(repository, mchen, workshop)

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    body.should contain "1 risky hunk</span> to read closely"
    body.should contain %(href="#risk-1")
    body.should contain %(id="risk-1" data-risk)
    body.should contain "Risky hunk 1 of 1"
    body.should_not contain %(id="risk-2")
  end

  it "leaves a mechanical change open and offers nothing to step through" do
    mchen, organization, repository, workshop = setup
    workshop.commit("docs", "Docs", {"docs/notes.md" => "notes, rewritten\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Reword the notes", "docs").review

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    body.should contain "Low risk"
    body.should contain "Comments and docs only"
    body.scan(/<details class="panel file" id="f\d+" data-path="[^"]+" open>/).size.should eq 1
    body.should_not contain "data-risk"
    body.should_not contain "to read closely"
    Revision.find_by!(review_id: review.id.not_nil!).note.should eq "Comments and docs only · 1 file"
  end

  it "shows which claims point into the diff" do
    mchen, organization, repository, workshop = setup
    review = risky_review(repository, mchen, workshop,
      "Login checks the password src/auth/login.rb:2\n<b>Nothing</b> else changes\n- The app stays the same src/app.rb:900\nNotes updated notes.md:1")
    file = RevisionFile.find_by!(path: "src/auth/login.rb")
    notes = RevisionFile.find_by!(path: "docs/notes.md")

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    body.should contain "Claims by mchen, checked against v1"
    body.should contain %(href="/acme/reviews/#{review.number}?rev=1#f#{file.id}-R2">login.rb:2</a>)
    body.should contain %(#f#{notes.id}-R1">notes.md:1</a>)
    body.should contain "&lt;b&gt;Nothing&lt;/b&gt; else changes"
    body.should contain %(<span class="mono muted" title="app.rb:900 is not part of this revision's diff.">app.rb:900</span>)
    body.should contain %(At lines this revision changes <span class="count">2</span>)
    body.should contain %(<span class="tag reach">Outside the diff</span> <span class="count">1</span>)
    body.should contain %(Pointing at no line <span class="count">1</span>)
    # A claim is never marked as verified: the page says where it points, not that it is true.
    body.should_not contain "In the diff</span>"
    body.should_not contain %(class="state ok")
  end

  it "shows the lines a claim points at outside the diff, read from Git" do
    mchen, organization, repository, workshop = setup
    workshop.commit("reach", "Change", {"src/app.rb" => "line one\n" + (2..12).map { |n| "line #{n}" }.join("\n") + "\n"}, from: "main")
    claims = "Line 1 is spelled out src/app.rb:1\nLine 10 is read by the report app.rb:10\nThe readme still describes it README.md:3\nGone missing.rb:4"
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Spell out line one", "reach",
      intent: "Line 1 reads as a word.", claims: Vintage::Reviews::Claims.parse(claims)).review
    file = RevisionFile.find_by!(path: "src/app.rb")

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    # Under the file it belongs to: the line pointed at, with the lines around it.
    drawer = body.index!(%(<details class="peek" id="peek-1">))
    (body.index!(%(id="f#{file.id}")) < drawer).should be_true
    body.should contain %(<a class="link mono" href="#peek-1" data-peek)
    body.should contain %(<div class="diff-line at" id="peek-1-R10"><span class="n"></span><span class="n">10</span><span class="s"></span><span class="t">line )
    body.should contain %(id="peek-1-R7")
    body.should contain %(id="peek-1-R12")
    body.should_not contain %(id="peek-1-R6")
    # A file the revision does not change gets its drawer after the files.
    body.should contain "Lines the author points at in files this page does not show as changed"
    body.should contain %(<div class="diff-line at" id="peek-2-R3"><span class="n"></span><span class="n">3</span><span class="s"></span><span class="t">A small service.</span></div>)
    # A file Git does not have stays a claim in words.
    body.should_not contain %(id="peek-3")
    body.should contain "missing.rb:4</span>"
    # Why the file is where it is in the list, and what to check before approving.
    body.should contain "Logic · 1 line outside the diff</span>"
    body.should contain "Required carefulness"
    body.should contain "3 lines outside the diff. Before approving:"
    body.should contain "Check app.rb:10: the author points at it, and it is not part of the diff."
    body.should contain %(<a class="link mono" href="#peek-1" data-peek>app.rb:10</a>)
    body.should contain %(<span class="strong">1 logic hunk</span> to read closely)
    body.should_not contain "Intent mismatch"
  end

  it "shows no drawers while two revisions are compared" do
    mchen, organization, repository, workshop = setup
    workshop.commit("reach", "Change", {"src/app.rb" => "line one\n" + (2..12).map { |n| "line #{n}" }.join("\n") + "\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Spell out line one", "reach",
      intent: "Line 1 reads as a word.", claims: Vintage::Reviews::Claims.parse("Line 10 is read by the report app.rb:10")).review
    workshop.commit("reach", "Again", {"src/app.rb" => "line one\nline two\n" + (3..12).map { |n| "line #{n}" }.join("\n") + "\n"})
    client = Web.signed_in_as(mchen)
    Web.post(client, "/acme/reviews/#{review.number}/revisions")

    body = Web.get(client, "/acme/reviews/#{review.number}?from=1&rev=2").body
    body.should contain "v1 → v2:"
    body.should_not contain %(class="peek")
    body.should_not contain "Required carefulness"
  end

  it "says what the change does beyond what its review says, linked to the file" do
    mchen, organization, repository, workshop = setup
    workshop.commit("typo", "Typo", {"README.md" => "# App\n\nA smal service.\n", "src/auth/login.rb" => "def login\n  check(password)\nend\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Fix typo in README", "typo").review
    file = RevisionFile.find_by!(path: "src/auth/login.rb")

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}").body
    body.should contain %(<section class="mismatch" id="mismatch" role="status")
    body.should contain "Intent mismatch in v1"
    body.should contain %(<span class="tag hi">Security sensitive</span>)
    body.should contain "The review says it fixes a typo, but src/auth/login.rb changes security-sensitive code."
    body.should contain %(href="/acme/reviews/#{review.number}?rev=1#f#{file.id}">src/auth/login.rb</a>)
    body.should_not contain "Matches what it says"
    # The mismatch comes before what the review says, and before the diff.
    (body.index!("Intent mismatch in v1") < body.index!("did not say what this change is for")).should be_true
    body.should contain "High risk · Mismatch"
    body.should contain %(<span class="chip hi">High caution</span>)
    body.should contain "The description and the diff disagree. Before approving:"
    body.should contain "Confirm that the security-sensitive change in src/auth/login.rb is intended."
    body.should contain %(<a class="link mono" href="#f#{file.id}">login.rb</a>)
    body.should contain "Resolve the mismatch between the description and the diff, or approve knowing it."
    body.should contain %(<span class="dot hi" aria-hidden="true"></span>Security sensitive · beyond the description</span>)
    # A person's review has no agent to instruct.
    body.should_not contain "to fix the description or the diff"

    honest = risky_review(repository, mchen, workshop)
    matching = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{honest.number}").body
    matching.should contain "Matches what it says (checked by rules)."
    matching.should_not contain %(class="mismatch")
    matching.should_not contain "Required carefulness"
    matching.should contain "1 risky hunk</span> to read closely"
  end

  it "classifies what changed between two revisions" do
    mchen, organization, repository, workshop = setup
    review = risky_review(repository, mchen, workshop)
    workshop.commit("risky", "Explain", {"src/app.rb" => "# why\nline 1\nline two\n"})
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id), Fixtures.author(mchen))

    body = Web.get(Web.signed_in_as(mchen), "/acme/reviews/#{review.number}?from=1&rev=2").body
    body.should contain "Changed since v1"
    body.should contain %(<span class="tag">Comments and docs only</span>)
    body.should_not contain "data-risk"
    body.should_not contain "login.rb</span>"
  end

  it "classifies a revision again when the rules are newer than its tags" do
    mchen, organization, repository, workshop = setup
    review = risky_review(repository, mchen, workshop)
    Revision.where(review_id: review.id.not_nil!).update_all(risk: nil, tags: nil, note: nil, risky_hunks: 0, classified: 0)
    RevisionFile.where(path: "src/auth/login.rb").update_all(risk: nil, tags: nil)
    client = Web.signed_in_as(mchen)

    Web.get(client, "/acme/inbox").body.should contain "Security-sensitive change in login.rb"
    revision = Revision.find_by!(review_id: review.id.not_nil!)
    revision.risk.should eq "high"
    revision.classified.should eq Vintage::Semantic::VERSION
    RevisionFile.find_by!(path: "src/auth/login.rb").risk.should eq "high"
  end
end

describe "inbox by risk" do
  it "puts the riskiest review first, whatever was touched last" do
    mchen, organization, repository, workshop = setup
    risky_review(repository, mchen, workshop)
    workshop.commit("docs", "Docs", {"docs/notes.md" => "notes, rewritten\n"}, from: "main")
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Reword the notes", "docs")
    open_review(repository, mchen, workshop, title: "Spell out five")

    body = Web.get(Web.signed_in_as(mchen), "/acme/inbox").body
    high = body.index!("Security and high-risk logic")
    risky = body.index!("Check passwords at login")
    medium = body.index!("Quick intent check")
    logic = body.index!("Spell out five")
    low = body.index!(%(id="group-low"))
    docs = body.index!("Reword the notes")
    (high < risky < medium < logic < low < docs).should be_true
    body.should contain %(<span class="risk high">)
    body.should contain "Logic changed in app.rb"
  end

  it "lists a review that has not been read under its own heading" do
    mchen, organization, repository, workshop = setup
    Vintage::Background.inline = false
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Waiting for Git", "nowhere")

    body = Web.get(Web.signed_in_as(mchen), "/acme/inbox").body
    body.should contain "Not read yet"
    body.should contain "Reading from Git"
  ensure
    Vintage::Background.inline = true
  end
end
