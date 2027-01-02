require "../spec_helper"
require "openssl/hmac"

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

private record Scene, organization : Organization, ana : User, ben : User, owner : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

# acme/platform and acme/docs on a host with an installation token; `owner` administers the organization.
private def scene(mirror : Bool = true) : Scene
  local = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  Vintage::Hosts.current = TokenHost.new(local)
  Fixtures.app
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  owner = Fixtures.user("owner")
  organization = Fixtures.organization("acme", members: [ana, ben], admins: [owner], repositories: ["platform", "docs"])
  repository = Fixtures.repository(organization, "platform")
  repository.pull_requests = mirror
  repository.save!
  workshop = Vintage::Hosts::Workshop.for(local, repository)
  workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => "line 1\nline 2\n"})
  Scene.new(organization, ana, ben, owner, repository, workshop)
end

private def opened(scene : Scene, branch : String = "greeting", title : String = "Greet people") : Review
  scene.workshop.commit(branch, title, {"src/#{branch}.rb" => "puts :hello\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(scene.repository, Fixtures.author(scene.ana), title, branch).review
end

private def status(review : Review) : String
  Review.find!(review.id.not_nil!).status
end

private def post_webhook(body : String, event : String, secret : String = "hook-secret")
  Web.client.post "/webhooks/github", body: body, headers: {
    "Content-Type"        => "application/json",
    "X-GitHub-Event"      => event,
    "X-GitHub-Delivery"   => Random::Secure.hex(8),
    "X-Hub-Signature-256" => "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, secret, body)}",
  }
end

private def payload(scene : Scene, action : String, pull : Vintage::GitHub::PullRequest, sender : String = "ana") : String
  {
    action:       action,
    repository:   {id: scene.repository.github_id},
    sender:       {login: sender},
    pull_request: {
      number: pull.number, state: pull.state, merged: pull.merged, draft: pull.draft, title: pull.title, body: pull.body,
      html_url: pull.html_url, user: {login: pull.author},
      head: {ref: pull.head_ref, sha: pull.head_sha, repo: {full_name: pull.head_repository}},
      base: {ref: pull.base_ref},
    },
  }.to_json
end

describe "closing a review" do
  it "lets the author close a review and open it again, each answered with a redirect" do
    scene = scene(mirror: false)
    review = opened(scene)
    ana = Web.signed_in_as(scene.ana)

    page = Web.get(ana, "/acme/reviews/1")
    page.body.should contain %(action="/acme/reviews/1/close")
    page.body.should_not contain %(action="/acme/reviews/1/reopen")

    closed = Web.post(ana, "/acme/reviews/1/close")
    closed.status_code.should eq 303
    closed.location.should eq "/acme/reviews/1"
    status(review).should eq Review::CLOSED

    after = Web.get(ana, "/acme/reviews/1")
    after.body.should contain "V-1 is closed."
    after.body.should contain "Closed by ana"
    after.body.should contain "still needed when it was closed"
    after.body.should_not contain "Waiting for approval"
    after.body.should contain %(action="/acme/reviews/1/reopen")
    after.body.should_not contain %(action="/acme/reviews/1/close")

    Web.post(ana, "/acme/reviews/1/reopen").status_code.should eq 303
    status(review).should eq Review::OPEN
    Web.get(ana, "/acme/reviews/1").body.should contain "V-1 is open again."
  end

  it "takes a closed review out of the landing queue" do
    scene = scene(mirror: false)
    scene.repository.landing_enabled = true
    scene.repository.save!
    review = opened(scene)
    ana = Web.signed_in_as(scene.ana)
    Web.post(ana, "/acme/reviews/1/landing")
    Review.find!(review.id.not_nil!).land_requested_at.should_not be_nil

    Web.post(ana, "/acme/reviews/1/close")

    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    status(review).should eq Review::CLOSED
  end

  it "refuses a reader who is not the author, and does not offer it" do
    scene = scene(mirror: false)
    review = opened(scene)
    Vintage::Hosts.current = ReadersHost.new(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin")), ["ben"])
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/reviews/1").body.should_not contain %(action="/acme/reviews/1/close")
    Web.post(ben, "/acme/reviews/1/close").status_code.should eq 303
    status(review).should eq Review::OPEN
    Web.get(ben, "/acme/reviews/1").body.should contain "needs write access"

    Vintage::Reviews::Close.run(Review.find!(review.id.not_nil!), "ana")
    Web.post(ben, "/acme/reviews/1/reopen").status_code.should eq 303
    status(review).should eq Review::CLOSED
  end

  it "answers 404 for a review of another organization" do
    scene = scene(mirror: false)
    opened(scene)
    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve], repositories: ["platform"])
    client = Web.signed_in_as(eve)

    Web.post(client, "/acme/reviews/1/close").status_code.should eq 404
    Web.post(client, "/globex/reviews/1/close").status_code.should eq 404
    Review.first!.status.should eq Review::OPEN
  end
end

describe "the pull request of a review" do
  it "is linked from the review page and given to the agent that asks for feedback" do
    scene = scene()
    opened(scene)
    _, token = Fixtures.agent(scene.organization, scene.ana)

    page = Web.get(Web.signed_in_as(scene.ana), "/acme/reviews/1")
    page.body.should contain %(href="https://github.com/acme/platform/pull/1")
    page.body.should contain "PR #1"

    feedback = Web.client.get "/api/v1/reviews/1", headers: Web.agent(token)
    feedback.status_code.should eq 200
    feedback.json["pull_request_url"].as_s.should eq "https://github.com/acme/platform/pull/1"
  end

  it "says on the review when GitHub refused the pull request" do
    scene = scene()
    github.failure = Vintage::GitHub::Error.new(403, "GitHub answered 403: Resource not accessible by integration")
    opened(scene)
    github.failure = nil

    page = Web.get(Web.signed_in_as(scene.ana), "/acme/reviews/1")
    page.body.should contain "The pull request on GitHub is out of date: GitHub answered 403: Resource not accessible by integration"
    page.body.should_not contain "PR #"
  end

  it "closes on GitHub when the review is closed from its page" do
    scene = scene()
    opened(scene)

    Web.post(Web.signed_in_as(scene.ana), "/acme/reviews/1/close")

    github.pulls["acme/platform"].first.state.should eq "closed"
    github.comments.last[2].should eq "The review was closed by `ana`."
  end
end

describe "the pull request switch of a repository" do
  it "is the owner's: turning it on opens pull requests for open reviews and adopts the ones on GitHub" do
    scene = scene(mirror: false)
    opened(scene)
    tip = scene.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    github.open_pull("acme/platform", "Fix the thing", "fix", tip, author: "ben")
    owner = Web.signed_in_as(scene.owner)

    page = Web.get(owner, "/acme/settings/repositories")
    page.body.should contain %(action="/acme/settings/repositories/platform/pull-requests")
    page.body.should contain %(aria-checked="false" aria-label="Mirror reviews of platform as pull requests")

    saved = Web.post(owner, "/acme/settings/repositories/platform/pull-requests", {"mirror" => "on"})
    saved.status_code.should eq 303
    saved.location.should eq "/acme/settings/repositories"

    Repository.find!(scene.repository.id.not_nil!).pull_requests.should be_true
    Review.find_by!(number: 1).pull_number.should eq 2
    adopted = Review.find_by!(pull_number: 1)
    adopted.origin.should eq Review::GITHUB
    adopted.title.should eq "Fix the thing"
    after = Web.get(owner, "/acme/settings/repositories")
    after.body.should contain "Reviews of acme/platform are mirrored as pull requests."
    after.body.should contain %(aria-checked="true" aria-label="Mirror reviews of platform as pull requests")

    Web.post(owner, "/acme/settings/repositories/platform/pull-requests").status_code.should eq 303
    Repository.find!(scene.repository.id.not_nil!).pull_requests.should be_false
    github.pulls["acme/platform"].all?(&.open?).should be_true
  end

  it "is refused to a member, to another organization's owner, and for a value it does not know" do
    scene = scene(mirror: false)
    mallory = Fixtures.user("mallory")
    Fixtures.organization("globex", admins: [mallory], repositories: ["platform"])

    Web.post(Web.signed_in_as(scene.ana), "/acme/settings/repositories/platform/pull-requests", {"mirror" => "on"}).status_code.should eq 403
    Web.post(Web.signed_in_as(mallory), "/acme/settings/repositories/platform/pull-requests", {"mirror" => "on"}).status_code.should eq 404
    Repository.find!(scene.repository.id.not_nil!).pull_requests.should be_false
    Web.get(Web.signed_in_as(scene.ana), "/acme/settings/repositories").body.should_not contain "pull-requests"

    Web.post(Web.signed_in_as(scene.owner), "/acme/settings/repositories/platform/pull-requests", {"mirror" => "yes"}).status_code.should eq 422
    Web.post(Web.signed_in_as(scene.owner), "/acme/settings/repositories/nothing/pull-requests", {"mirror" => "on"}).status_code.should eq 404
    Repository.find!(scene.repository.id.not_nil!).pull_requests.should be_false
  end
end

describe "a pull_request webhook" do
  it "opens a review for a signed delivery, adds a revision on a push and closes it with the pull request" do
    scene = scene()
    tip = scene.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    pull = github.open_pull("acme/platform", "Fix the thing", "fix", tip, body: "Because.", author: "ben")

    post_webhook(payload(scene, "opened", pull, "ben"), "pull_request").status_code.should eq 202
    review = Review.find_by!(pull_number: 1)
    review.title.should eq "Fix the thing"
    review.author_user_id.should eq scene.ben.id

    more = scene.workshop.commit("fix", "More", {"src/fix.rb" => "2\n"})
    pushed = github.change_pull("acme/platform", 1, &.copy_with(head_sha: more))
    post_webhook(payload(scene, "synchronize", pushed, "ben"), "pull_request").status_code.should eq 202
    Revision.where(review_id: review.id.not_nil!).count.should eq 2

    closed = github.change_pull("acme/platform", 1, &.copy_with(state: "closed"))
    post_webhook(payload(scene, "closed", closed, "ana"), "pull_request").status_code.should eq 202
    status(review).should eq Review::CLOSED
    Review.find!(review.id.not_nil!).closed_by.should eq "ana"
  end

  it "changes nothing with a wrong signature, for a repository Vintage does not know, or with the switch off" do
    scene = scene()
    tip = scene.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    pull = github.open_pull("acme/platform", "Fix the thing", "fix", tip)

    post_webhook(payload(scene, "opened", pull), "pull_request", secret: "guess").status_code.should eq 401
    unknown = payload(scene, "opened", pull).sub(%("id":#{scene.repository.github_id}), %("id":1))
    post_webhook(unknown, "pull_request").status_code.should eq 202
    Review.count.should eq 0

    scene.repository.pull_requests = false
    scene.repository.save!
    post_webhook(payload(scene, "opened", pull), "pull_request").status_code.should eq 202
    Review.count.should eq 0
    WebhookDelivery.where(state: WebhookDelivery::IGNORED).count.should eq 2
  end
end
