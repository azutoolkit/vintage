require "../spec_helper"

# The local host, except that the people in `readers` may read every repository and write none.
private class ReadersHost < Vintage::Hosts::Host
  def initialize(@host : Vintage::Hosts::Local, @readers : Array(String))
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    @readers.includes?(login) ? Vintage::GitHub::Permission::Read : @host.permission(organization, repository, login)
  end
end

private def person(organization : Organization, login : String) : User
  user = Fixtures.user(login)
  Membership.new(organization.id.not_nil!, user.github_id.not_nil!, login, Membership::MEMBER).save!
  user
end

private def setup(agent : Bool = false)
  author = Fixtures.user("priya")
  organization = Fixtures.organization("acme", members: [author], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line six" : "line #{n}" }.join("\n") + "\n"}, from: "main")
  by = agent ? Vintage::Reviews::Author.new(Review::AGENT, "refactor-bot", nil, 77_i64) : Fixtures.author(author)
  review = Vintage::Reviews::Submit.new.open(repository, by, "Rename line six", "work").review
  {author, organization, workshop, review}
end

private def file_anchor(review : Review) : String
  revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
  "f#{RevisionFile.find_by!(revision_id: revision.id.not_nil!, path: "src/app.rb").id}"
end

describe "threads on a review" do
  it "starts a thread on a line of the diff and shows it under that line" do
    _author, organization, _workshop, review = setup
    mchen = person(organization, "mchen")
    client = Web.signed_in_as(mchen)

    response = Web.post(client, "/acme/reviews/1/threads",
      {"revision" => "1", "path" => "src/app.rb", "side" => "new", "line" => "6", "body" => "Why <b>six</b>?\nIt was fine."})
    response.status_code.should eq 303
    thread = ReviewThread.find_by!(review_id: review.id.not_nil!)
    response.location.should eq "/acme/reviews/1?rev=1#thread-#{thread.id}"
    thread.snippet.should eq "line six"
    thread.author_name.should eq "mchen"

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain %(id="thread-#{thread.id}" data-at="#{file_anchor(review)}-R6")
    page.should contain %(<div class="comment-body md"><p>Why &lt;b&gt;six&lt;/b&gt;?<br>\nIt was fine.</p></div>)
    page.should contain "app.rb:6"
    page.should contain "1 open"
  end

  it "draws the description and comments as Markdown, and keeps what was written for editing" do
    author, organization, _workshop, review = setup
    Review.where(id: review.id.not_nil!).update_all(
      intent: "## What\n\nRemoves **the portal**.\n\n- `catalog/`\n\n<script>alert(1)</script>\n\nA [link](javascript:alert(2)).",
      why: "See [the plan](https://example.com/plan).")
    mchen = person(organization, "mchen")
    client = Web.signed_in_as(mchen)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Is `catalog/` **really** unused?"})
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "path" => "src/app.rb", "side" => "new", "line" => "6", "body" => "A *pending* note", "mode" => "draft"})

    page = Web.get(client, "/acme/reviews/1").body

    page.should contain %(<div class="brief-text md"><h4>What</h4>\n<p>Removes <strong>the portal</strong>.</p>)
    page.should contain "<li><code>catalog/</code></li>"
    page.should contain "<p>&lt;script&gt;alert(1)&lt;/script&gt;</p>\n<p>A link.</p>"
    page.should_not contain "<script>alert(1)"
    page.should_not contain "javascript:alert"
    page.should contain %(<div class="brief-why md"><p>See <a href="https://example.com/plan" rel="noopener noreferrer nofollow">the plan</a>.</p></div>)
    page.should contain %(<div class="comment-body md"><p>Is <code>catalog/</code> <strong>really</strong> unused?</p></div>)
    page.should contain %(<div class="comment-body md"><p>A <em>pending</em> note</p></div>)
    # The box for editing a pending comment holds the text as it was written.
    page.should contain ">A *pending* note</textarea>"
    author.should_not be_nil
  end

  it "takes a thread about the whole change, a reply, and a thread on a removed line" do
    _author, organization, _workshop, review = setup
    mchen = person(organization, "mchen")
    client = Web.signed_in_as(mchen)

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Is this needed at all?"}).status_code.should eq 303
    general = ReviewThread.find_by!(review_id: review.id.not_nil!)
    general.path.should be_nil

    Web.post(client, "/acme/reviews/1/threads/#{general.id}/comments", {"body" => "Asking for a friend."}).location
      .should eq "/acme/reviews/1?rev=1#thread-#{general.id}"
    Comment.where(thread_id: general.id.not_nil!).order(id: :asc).all.map(&.body).should eq ["Is this needed at all?", "Asking for a friend."]
    ReviewThread.find!(general.id.not_nil!).comments_count.should eq 2

    Web.post(client, "/acme/reviews/1/threads",
      {"revision" => "1", "path" => "src/app.rb", "side" => "old", "line" => "6", "body" => "This was the good name."})
    removed = ReviewThread.where(review_id: review.id.not_nil!).order(id: :desc).first.not_nil!
    removed.side.should eq ReviewThread::OLD_SIDE
    removed.snippet.should eq "line 6"

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "The whole change"
    page.should contain %(data-at="#{file_anchor(review)}-L6")
    page.should contain "a removed line"
  end

  it "says why a comment was not saved" do
    _author, organization, _workshop, _review = setup
    client = Web.signed_in_as(person(organization, "mchen"))

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "path" => "src/app.rb", "line" => "900", "body" => "Here"})
    Web.get(client, "/acme/reviews/1").body.should contain "Line 900 of src/app.rb is not part of v1&#39;s diff"

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "7", "body" => "Here"})
    Web.get(client, "/acme/reviews/1").body.should contain "That revision is not part of V-1."

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "   "})
    Web.get(client, "/acme/reviews/1").body.should contain "Write something first"
    ReviewThread.count.should eq 0
  end

  it "lets the thread's author, the review's author and writers resolve it, and nobody else" do
    author, organization, _workshop, review = setup
    mchen = person(organization, "mchen")
    reader = person(organization, "reader")
    Vintage::Hosts.current = ReadersHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["reader", "mchen"])

    Web.post(Web.signed_in_as(mchen), "/acme/reviews/1/threads", {"revision" => "1", "body" => "Think again"})
    thread = ReviewThread.find_by!(review_id: review.id.not_nil!)

    client = Web.signed_in_as(reader)
    Web.post(client, "/acme/reviews/1/threads/#{thread.id}/resolve")
    ReviewThread.find!(thread.id.not_nil!).state.should eq ReviewThread::OPEN
    Web.get(client, "/acme/reviews/1").body.should contain "Only whoever started the thread"

    # Someone who can only read may still reply.
    Web.post(client, "/acme/reviews/1/threads/#{thread.id}/comments", {"body" => "I agree"})
    Comment.where(thread_id: thread.id.not_nil!).count.should eq 2

    Web.post(Web.signed_in_as(mchen), "/acme/reviews/1/threads/#{thread.id}/resolve")
    resolved = ReviewThread.find!(thread.id.not_nil!)
    resolved.state.should eq ReviewThread::RESOLVED
    resolved.resolved_by.should eq "mchen"

    client = Web.signed_in_as(author)
    Web.get(client, "/acme/reviews/1").body.should contain "Resolved by mchen"
    Web.post(client, "/acme/reviews/1/threads/#{thread.id}/reopen")
    ReviewThread.find!(thread.id.not_nil!).state.should eq ReviewThread::OPEN
  end

  it "hands an instruction to the agent that wrote the review, and shows what the agent is doing" do
    _author, organization, _workshop, review = setup(agent: true)
    mchen = person(organization, "mchen")
    client = Web.signed_in_as(mchen)

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Instruct refactor-bot"

    Web.post(client, "/acme/reviews/1/threads",
      {"revision" => "1", "path" => "src/app.rb", "line" => "6", "body" => "Keep the old name", "mode" => "instruct"})
    thread = ReviewThread.find_by!(review_id: review.id.not_nil!)
    task = AgentTask.find_by!(thread_id: thread.id.not_nil!)
    task.instruction.should eq "Keep the old name"

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Instruction to refactor-bot"
    page.should contain "Waiting for refactor-bot to pick this up."
    page.should contain "Attempt 1 of 3"

    # A second instruction waits for the answer to the first.
    Web.post(client, "/acme/reviews/1/threads/#{thread.id}/comments", {"body" => "And hurry", "mode" => "instruct"})
    Web.get(client, "/acme/reviews/1").body.should contain "refactor-bot has not answered the last instruction in this thread yet."
    AgentTask.count.should eq 1

    claimed = Vintage::Agents::Tasks.claim(77_i64).not_nil!
    Vintage::Agents::Tasks.progress(claimed, "Renaming it back")
    Web.get(client, "/acme/reviews/1").body.should contain "Renaming it back"
  end

  it "does not offer the agent on a person's review, and refuses a forged instruction" do
    _author, organization, _workshop, _review = setup
    client = Web.signed_in_as(person(organization, "mchen"))

    Web.get(client, "/acme/reviews/1").body.should_not contain %(value="instruct")
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Do it", "mode" => "instruct"})
    Web.get(client, "/acme/reviews/1").body.should contain "Only a review opened by an agent can be handed back to one."
    ReviewThread.count.should eq 0
    AgentTask.count.should eq 0
  end

  it "moves a thread to the new revision's page and keeps an outdated one readable" do
    author, organization, workshop, review = setup
    client = Web.signed_in_as(person(organization, "mchen"))
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "path" => "src/app.rb", "line" => "6", "body" => "Why six?"})
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "path" => "src/app.rb", "line" => "5", "body" => "And this one?"})

    lines = ["# top"] + (1..12).map { |n| n == 6 ? "line six" : (n == 5 ? "line five" : "line #{n}") }
    workshop.commit("work", "More", {"src/app.rb" => lines.join("\n") + "\n"})
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(author))

    second = Revision.find_by!(review_id: review.id.not_nil!, number: 2)
    anchor = "f#{RevisionFile.find_by!(revision_id: second.id.not_nil!, path: "src/app.rb").id}"
    page = Web.get(client, "/acme/reviews/1").body
    page.should contain %(data-at="#{anchor}-R7")
    page.should contain "app.rb:7"
    page.should contain "Outdated since v1"
    page.should contain "app.rb:5"

    # On the first revision's page the moved thread is listed with where it is now, not drawn in the old diff.
    old = Web.get(client, "/acme/reviews/1?rev=1").body
    old.should contain %(href="/acme/reviews/1?rev=2#thread-1")
    old.should_not contain %(data-at="f)
  end

  it "answers 404 to someone outside the organization, for threads and for the live stream" do
    _author, organization, _workshop, review = setup
    Web.post(Web.signed_in_as(person(organization, "mchen")), "/acme/reviews/1/threads", {"revision" => "1", "body" => "Hello"})
    thread = ReviewThread.find_by!(review_id: review.id.not_nil!)

    stranger = Web.signed_in_as(Fixtures.user("stranger"))
    Web.post(stranger, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Hi"}).status_code.should eq 404
    Web.post(stranger, "/acme/reviews/1/threads/#{thread.id}/comments", {"body" => "Hi"}).status_code.should eq 404
    Web.post(stranger, "/acme/reviews/1/threads/#{thread.id}/resolve").status_code.should eq 404
    Web.get(stranger, "/acme/reviews/1/events").status_code.should eq 404
    Web.get(stranger, "/acme/inbox/events").status_code.should eq 404
    Comment.count.should eq 1
    ReviewThread.find!(thread.id.not_nil!).state.should eq ReviewThread::OPEN
  end

  it "does not take a thread of another review through this review's address" do
    author, organization, workshop, review = setup
    workshop.commit("other", "Other", {"README.md" => "# App\n\nBigger.\n"}, from: "main")
    repository = Fixtures.repository(organization, "platform")
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Readme", "other")
    client = Web.signed_in_as(person(organization, "mchen"))
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "On the first"})
    thread = ReviewThread.find_by!(review_id: review.id.not_nil!)

    Web.post(client, "/acme/reviews/2/threads/#{thread.id}/comments", {"body" => "Wrong door"}).status_code.should eq 404
    Web.post(client, "/acme/reviews/2/threads/#{thread.id}/resolve").status_code.should eq 404
    Comment.count.should eq 1
  end
end
