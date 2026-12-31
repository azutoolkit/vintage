require "../spec_helper"

private record Setup, organization : Organization, mchen : User, owner : User, agent : Agent, token : String,
  workshop : Vintage::Hosts::Workshop, review : Review

# A review opened by an agent that mchen supervises: src/app.rb with line 6 changed.
private def setup(by_agent : Bool = true) : Setup
  mchen = Fixtures.user("mchen")
  owner = Fixtures.user("olga")
  organization = Fixtures.organization("acme", members: [mchen], admins: [owner], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line six" : "line #{n}" }.join("\n") + "\n"}, from: "main")
  agent, token = Fixtures.agent(organization, mchen)
  by = by_agent ? Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id) : Fixtures.author(owner)
  review = Vintage::Reviews::Submit.new.open(repository, by, "Rename line six", "work").review
  Setup.new(organization, mchen, owner, agent, token, workshop, review)
end

private def person(organization : Organization, login : String) : User
  user = Fixtures.user(login)
  Membership.new(organization.id.not_nil!, user.github_id.not_nil!, login, Membership::MEMBER).save!
  user
end

private def draft(client, line : Int32?, body : String)
  form = {"revision" => "1", "body" => body, "mode" => "draft"}
  form = form.merge({"path" => "src/app.rb", "side" => "new", "line" => line.to_s}) if line
  Web.post(client, "/acme/reviews/1/threads", form)
end

describe "reviewing in a batch" do
  it "keeps a pending comment for its author alone" do
    setup = setup()
    client = Web.signed_in_as(setup.mchen)

    response = draft(client, 6, "Keep the secret-draft name")
    response.status_code.should eq 303
    kept = DraftComment.first!
    response.location.should eq "/acme/reviews/1?rev=1#draft-#{kept.id}"
    ReviewThread.count.should eq 0
    AgentTask.count.should eq 0
    Notification.where(kind: Vintage::Notify::COMMENT).count.should eq 0

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "1 comment pending"
    page.should contain "Keep the secret-draft name"
    page.should contain %(id="draft-#{kept.id}" data-at=")
    page.should contain "Send to refactor-bot"

    # Nobody else: another member, an owner, the agent.
    [person(setup.organization, "ana"), setup.owner].each do |other|
      seen = Web.get(Web.signed_in_as(other), "/acme/reviews/1").body
      seen.should_not contain "secret-draft"
      seen.should_not contain "pending"
    end
    feedback = Web.client.get "/api/v1/reviews/1", headers: Web.agent(setup.token)
    feedback.body.should_not contain "secret-draft"
    Web.client.post("/api/v1/work", headers: Web.agent(setup.token), json: {"wait" => 0}).json["task"].raw.should be_nil

    # And nobody else's draft can be changed or thrown away.
    ana = Web.signed_in_as(person(setup.organization, "bo"))
    Web.post(ana, "/acme/reviews/1/drafts/#{kept.id}", {"body" => "Mine now"}).status_code.should eq 404
    Web.post(ana, "/acme/reviews/1/drafts/#{kept.id}/discard", {} of String => String).status_code.should eq 404
    DraftComment.first!.body.should eq "Keep the secret-draft name"
  end

  it "refuses a pending comment on a line outside the diff or on a hidden file, and lets one be edited and discarded" do
    setup = setup()
    client = Web.signed_in_as(setup.mchen)

    draft(client, 900, "Here")
    Web.get(client, "/acme/reviews/1").body.should contain "Line 900 of src/app.rb is not part of v1&#39;s diff"
    DraftComment.count.should eq 0

    draft(client, 6, "First words")
    kept = DraftComment.first!
    Web.post(client, "/acme/reviews/1/drafts/#{kept.id}", {"body" => "Better words"}).status_code.should eq 303
    DraftComment.first!.body.should eq "Better words"
    Web.post(client, "/acme/reviews/1/drafts/#{kept.id}/discard", {} of String => String).status_code.should eq 303
    DraftComment.count.should eq 0

    Organization.where(id: setup.organization.id.not_nil!).update_all(policy: "default:\n  approvals: 1\nvisibility:\n  - paths: [\"src/**\"]\n    teams: [security]\n")
    draft(Web.signed_in_as(person(setup.organization, "ana")), 6, "What is here?")
    DraftComment.count.should eq 0
  end

  it "sends the batch to the agent as one piece of work, tells people once, and takes one revision as the answer" do
    setup = setup()
    client = Web.signed_in_as(setup.owner)
    draft(client, 6, "Say six in digits")
    draft(client, 5, "Why is this line here?")

    sent = Web.post(client, "/acme/reviews/1/batch", {"summary" => "Small things only.", "action" => "agent", "revision" => "1"})
    sent.status_code.should eq 303
    batch = ReviewBatch.first!
    sent.location.should eq "/acme/reviews/1#batch-#{batch.id}"
    batch.to_agent.should be_true
    batch.comments_count.should eq 3
    DraftComment.count.should eq 0
    ReviewThread.all.map(&.batch_id).uniq.should eq [batch.id]
    tasks = AgentTask.order(id: :asc).all
    tasks.size.should eq 3
    tasks.map(&.batch_id).uniq.should eq [batch.id]
    tasks.all? { |task| task.state == AgentTask::QUEUED }.should be_true
    # The supervisor hears of three comments once.
    told = Notification.where(kind: Vintage::Notify::COMMENT).all
    told.map(&.key).uniq.should eq ["batch:#{batch.id}"]
    told = told.reject { |row| row.github_user_id == Notification::CHANNEL }
    told.size.should eq 1
    told.first.line.should contain "olga left 3 comments on V-1 and sent them to refactor-bot"

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Sent 3 comments to refactor-bot."
    page.should contain "an agent gets its work when it calls vintage_wait_for_work"
    page.should contain %(id="batch-#{batch.id}")
    page.should contain "Review by olga"
    page.should_not contain "comments pending"

    headers = Web.agent(setup.token)
    work = Web.client.post "/api/v1/work", headers: headers, json: {"wait" => 0}
    got = work.json["batch"]
    got["id"].should eq batch.id
    got["review"].should eq "V-1"
    got["repository"].should eq "acme/platform"
    got["asked_by"].should eq "olga"
    got["summary"].should eq "Small things only."
    got["tasks"].as_a.map(&.as_i64).should eq tasks.map(&.id)
    got["files"].as_a.size.should eq 1
    got["files"][0]["path"].should eq "src/app.rb"
    comments = got["files"][0]["comments"].as_a
    comments.map(&.["line"].as_i).should eq [5, 6]
    comments[1]["body"].should eq "Say six in digits"
    comments[1]["context"].as_s.should eq " 4  line 4\n 5  line 5\n-6  line 6\n+6  line six\n 7  line 7\n 8  line 8\n 9  line 9"
    got["general"].as_a.map(&.["body"].as_s).should eq ["Small things only."]
    work.json["task"]["id"].should eq tasks.first.id
    work.json["task"]["resumed"].should eq false
    AgentTask.all.all? { |task| task.state == AgentTask::CLAIMED }.should be_true

    # Asking again gives the same batch back, not new work.
    again = Web.client.post "/api/v1/work", headers: headers, json: {"wait" => 0}
    again.json["batch"]["tasks"].as_a.size.should eq 3
    again.json["task"]["resumed"].should eq true

    Web.client.post("/api/v1/tasks/#{tasks.last.id}/progress", headers: headers, json: {"message" => "Doing all three"})
    AgentTask.all.map(&.progress).uniq.should eq ["Doing all three"]

    setup.workshop.commit("work", "Digits", {"src/app.rb" => (1..12).map { |n| "line #{n}!" }.join("\n") + "\n"})
    revised = Web.client.post "/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1, "batch" => batch.id}
    revised.status_code.should eq 201
    revised.json["tasks_answered"].as_a.size.should eq 3
    AgentTask.all.all? { |task| task.state == AgentTask::DONE }.should be_true
    Web.client.post("/api/v1/work", headers: headers, json: {"wait" => 0}).json["task"].raw.should be_nil
  end

  it "posts comments without instructing anyone, and still hands a single instruction over alone" do
    setup = setup()
    client = Web.signed_in_as(setup.owner)
    draft(client, 6, "Just a thought")
    draft(client, nil, "And another")

    Web.post(client, "/acme/reviews/1/batch", {"action" => "post"}).status_code.should eq 303
    ReviewThread.count.should eq 2
    AgentTask.count.should eq 0
    ReviewBatch.first!.to_agent.should be_false
    Web.get(client, "/acme/reviews/1").body.should contain "Posted 2 comments."

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Undo this", "mode" => "instruct"})
    Web.get(client, "/acme/reviews/1").body.should contain "Sent to refactor-bot."
    work = Web.client.post "/api/v1/work", headers: Web.agent(setup.token), json: {"wait" => 0}
    work.json["task"]["instruction"].should eq "Undo this"
    work.json["batch"].raw.should be_nil
  end

  it "does not send a batch to an agent on a person's review, and discards all" do
    setup = setup(by_agent: false)
    client = Web.signed_in_as(setup.mchen)
    draft(client, 6, "One")
    Web.get(client, "/acme/reviews/1").body.should_not contain %(value="agent")

    Web.post(client, "/acme/reviews/1/batch", {"action" => "agent"})
    Web.get(client, "/acme/reviews/1").body.should contain "Only a review opened by an agent can be handed back to one."
    DraftComment.count.should eq 1
    ReviewThread.count.should eq 0

    Web.post(client, "/acme/reviews/1/batch", {"action" => "discard"})
    DraftComment.count.should eq 0
    Web.get(client, "/acme/reviews/1").body.should contain "Discarded 1 pending comment."
  end

  it "refuses the instruction the agent already has" do
    setup = setup()
    client = Web.signed_in_as(setup.owner)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Keep the old name", "mode" => "instruct"})
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "  Keep the old name\r\n", "mode" => "instruct"})
    Web.get(client, "/acme/reviews/1").body.should contain "refactor-bot already has this instruction and has not answered it yet"
    AgentTask.count.should eq 1
    ReviewThread.count.should eq 1

    # Once answered, it can be said again.
    Vintage::Agents::Tasks.finish(Vintage::Agents::Tasks.claim(setup.agent.id.not_nil!).not_nil!)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Keep the old name", "mode" => "instruct"})
    AgentTask.count.should eq 2
  end
end

describe "deleting a comment" do
  it "takes a lone comment's thread with it, and leaves a line where others replied" do
    setup = setup()
    client = Web.signed_in_as(setup.mchen)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Alone here"})
    lone = ReviewThread.first!
    comment = Comment.first!
    Web.get(client, "/acme/reviews/1").body.should contain "/threads/#{lone.id}/comments/#{comment.id}/delete"

    Web.post(client, "/acme/reviews/1/threads/#{lone.id}/comments/#{comment.id}/delete", {} of String => String).status_code.should eq 303
    ReviewThread.count.should eq 0
    Comment.count.should eq 0

    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "The erased words"})
    thread = ReviewThread.first!
    first = Comment.first!
    Web.post(Web.signed_in_as(setup.owner), "/acme/reviews/1/threads/#{thread.id}/comments", {"body" => "A reply"})
    Web.post(Web.signed_in_as(setup.mchen), "/acme/reviews/1/threads/#{thread.id}/comments/#{first.id}/delete", {} of String => String)
    kept = Comment.find!(first.id.not_nil!)
    kept.body.should eq ""
    kept.deleted_by.should eq "mchen"
    page = Web.get(Web.signed_in_as(setup.mchen), "/acme/reviews/1").body
    page.should contain "Deleted by mchen"
    page.should_not contain "The erased words"
    page.should contain "A reply"
    Web.client.get("/api/v1/reviews/1", headers: Web.agent(setup.token)).body.should_not contain "The erased words"
  end

  it "lets only the author or an owner delete" do
    setup = setup()
    Web.post(Web.signed_in_as(setup.mchen), "/acme/reviews/1/threads", {"revision" => "1", "body" => "Mine"})
    thread = ReviewThread.first!
    comment = Comment.first!
    path = "/acme/reviews/1/threads/#{thread.id}/comments/#{comment.id}/delete"

    ana = Web.signed_in_as(person(setup.organization, "ana"))
    Web.get(ana, "/acme/reviews/1").body.should_not contain path
    Web.post(ana, path, {} of String => String).status_code.should eq 303
    Web.get(ana, "/acme/reviews/1").body.should contain "Only whoever wrote a comment, or an owner of acme, can delete it."
    Comment.count.should eq 1

    owner = Web.signed_in_as(setup.owner)
    Web.get(owner, "/acme/reviews/1").body.should contain path
    Web.post(owner, path, {} of String => String)
    Comment.count.should eq 0
  end

  it "withdraws an instruction the agent has not answered" do
    setup = setup()
    client = Web.signed_in_as(setup.owner)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "First thing", "mode" => "instruct"})
    thread = ReviewThread.first!
    Web.post(Web.signed_in_as(setup.mchen), "/acme/reviews/1/threads/#{thread.id}/comments", {"body" => "Agreed"})
    client = Web.signed_in_as(setup.owner)
    Web.post(client, "/acme/reviews/1/threads/#{thread.id}/comments/#{Comment.first!.id}/delete", {} of String => String)

    task = AgentTask.first!
    task.state.should eq AgentTask::FAILED
    task.failure.should eq "Withdrawn by @olga."
    Web.get(client, "/acme/reviews/1").body.should contain "Withdrawn by @olga."
    Web.client.post("/api/v1/work", headers: Web.agent(setup.token), json: {"wait" => 0}).json["task"].raw.should be_nil
    Notification.where(kind: Vintage::Notify::AGENT_STUCK).count.should eq 0
  end

  it "lets an agent delete its own comment and nobody else's" do
    setup = setup()
    headers = Web.agent(setup.token)
    Web.post(Web.signed_in_as(setup.mchen), "/acme/reviews/1/threads", {"revision" => "1", "body" => "A question"})
    thread = ReviewThread.first!
    Web.client.post("/api/v1/threads/#{thread.id}/replies", headers: headers, json: {"body" => "An answer"}).status_code.should eq 200
    theirs, own = Comment.order(id: :asc).all

    Web.client.post("/api/v1/comments/#{theirs.id}/delete", headers: headers, json: {} of String => String).status_code.should_not eq 200
    Comment.find!(theirs.id.not_nil!).body.should eq "A question"
    deleted = Web.client.post("/api/v1/comments/#{own.id}/delete", headers: headers, json: {} of String => String)
    deleted.status_code.should eq 200
    Comment.find!(own.id.not_nil!).deleted_by.should eq "refactor-bot"
  end
end

describe "threads that fold" do
  it "draws an open thread open and a resolved one closed, with no thread list in the rail" do
    setup = setup()
    client = Web.signed_in_as(setup.mchen)
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Still open"})
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "Done with"})
    open, done = ReviewThread.order(id: :asc).all
    Web.post(client, "/acme/reviews/1/threads/#{done.id}/resolve", {} of String => String)

    page = Web.get(client, "/acme/reviews/1").body
    page.should match(/<details class="thread is-open" id="thread-#{open.id}"[^>]* open>/)
    page.should match(/<details class="thread is-resolved" id="thread-#{done.id}"[^>]*aria-label="[^"]*">/)
    page.should contain "Collapse all"
    page.should_not contain %(id="thread-list")
    page.should match(/id="open-threads"[^>]*>Activity<span data-live="part-activity"> <span class="count">1 open<\/span></)
  end

  it "finds the instruction the agent already has, whatever its spacing" do
    setup = setup()
    client = Web.signed_in_as(setup.owner)
    revision = Revision.first!
    text = "v1 does more than this review says."
    Vintage::Threads::Open.new.call(setup.review, revision, Fixtures.author(setup.owner), text, instruct: true)
    Vintage::Agents::Tasks.repeat(setup.review, " #{text}\r\n").should_not be_nil
    Vintage::Agents::Tasks.repeat(setup.review, "Something else").should be_nil
  end
end
