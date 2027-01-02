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

private record Scene, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

# acme/platform with landing on. `ci: false` leaves the checks to the example.
private def scene(ci : Bool = true, landing : Bool = true, admins : Array(User) = [] of User) : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: ci)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], admins: admins, repositories: ["platform", "docs"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = landing
  repository.save!
  Scene.new(organization, ana, ben, repository, Fixtures.seeded(repository))
end

private def opened(scene : Scene, branch : String = "greeting", title : String = "Greet people") : Review
  scene.workshop.commit(branch, title, {"src/#{branch}.rb" => "puts :hello\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(scene.repository, Fixtures.author(scene.ana), title, branch).review
end

private def approve(scene : Scene, review : Review) : Nil
  Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ben)
end

private def status(review : Review) : String
  Review.find!(review.id.not_nil!).status
end

private def entry(review : Review) : LandingEntry
  LandingEntry.where(review_id: review.id.not_nil!).order(id: :desc).first!
end

private def deliver(event : String, payload) : Vintage::Webhooks::Receive::Outcome
  body = payload.to_json
  signature = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "hook-secret", body)}"
  Vintage::Webhooks::Receive.call(body, signature, Random::Secure.hex(8), event)
end

describe "landing a review from its page" do
  it "holds a change that does more than it says until it has its approvals" do
    scene = scene()
    scene.workshop.commit("typo", "Typo", {"README.md" => "# App\n\nA smal service.\n", "src/app.rb" => "line 1\nline two\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(scene.repository, Fixtures.author(scene.ana), "Fix typo in README", "typo").review
    ben = Web.signed_in_as(scene.ben)

    page = Web.get(ben, "/acme/reviews/1").body
    page.should contain "Held by mismatch"
    page.should contain %(<button class="btn" type="button" disabled>Land when approved</button>)
    page.should contain "V-1 does more than its review says. It can be asked to land once v1 has its approvals, or once the mismatch is resolved."
    page.should_not contain %(action="/acme/reviews/1/landing")

    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    Web.get(ben, "/acme/reviews/1").body.should contain "V-1 does more than its review says."

    Web.post(ben, "/acme/reviews/1/approvals", {"revision" => "1", "acknowledged" => "1"})
    approved = Web.get(ben, "/acme/reviews/1").body
    approved.should_not contain "Held by mismatch"
    approved.should contain %(action="/acme/reviews/1/landing")
    approved.should contain "Land V-1"
    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    status(review).should eq Review::LANDED
  end

  it "says on its pages when the operator holds landing" do
    scene = scene()
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/landing").body.should_not contain "on hold"
    Azu::Features.with(:landing, false) do
      Web.get(ben, "/acme/landing").body.should contain Vintage::Landing::Hold::SENTENCE
      Web.get(ben, "/acme/landing/platform").body.should contain Vintage::Landing::Hold::SENTENCE
    end
  end

  it "lets a change that is what it says be asked for ahead of its approvals" do
    scene = scene()
    review = opened(scene)
    ben = Web.signed_in_as(scene.ben)

    page = Web.get(ben, "/acme/reviews/1").body
    page.should_not contain "Held by mismatch"
    page.should contain "Land when approved"
    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    Review.find!(review.id.not_nil!).land_requested_at.should_not be_nil
  end

  it "offers to land an approved review, and lands it when someone with write access asks" do
    scene = scene()
    review = opened(scene)
    approve(scene, review)
    ben = Web.signed_in_as(scene.ben)

    page = Web.get(ben, "/acme/reviews/1")
    page.body.should contain %(action="/acme/reviews/1/landing")
    page.body.should contain "Land V-1"
    page.body.should contain "Not queued"

    asked = Web.post(ben, "/acme/reviews/1/landing")
    asked.status_code.should eq 303
    asked.location.should eq "/acme/reviews/1"
    status(review).should eq Review::LANDED
    scene.workshop.tip("main").should eq entry(review).landed_sha

    after = Web.get(ben, "/acme/reviews/1")
    after.body.should contain "V-1 is next to land."
    after.body.should match(/Landed on main as [0-9a-f]{7}\./)
    after.body.should_not contain %(action="/acme/reviews/1/landing")
    after.body.should contain %(href="/acme/landing/platform")
  end

  it "takes an early request and lands the review the moment it is approved" do
    scene = scene()
    review = opened(scene)
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/reviews/1").body.should contain "Land when approved"
    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    status(review).should eq Review::OPEN

    waiting = Web.get(ben, "/acme/reviews/1")
    waiting.body.should contain "V-1 lands as soon as it has its approvals."
    waiting.body.should contain "Waiting for approval"
    waiting.body.should contain "Lands as soon as it has its approvals, asked by @ben."
    waiting.body.should contain %(action="/acme/reviews/1/landing/cancel")

    approve(scene, review)
    status(review).should eq Review::LANDED
  end

  it "shows a review under test with its checks, and takes it out of the queue when asked" do
    scene = scene(ci: false)
    review = opened(scene)
    approve(scene, review)
    ben = Web.signed_in_as(scene.ben)
    Web.post(ben, "/acme/reviews/1/landing")
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
    Vintage::Landing::Checks.record(scene.repository, tip, "build", Check::PENDING)

    page = Web.get(ben, "/acme/reviews/1")
    page.body.should contain "Testing"
    page.body.should contain "Being tested on top of main as #{tip[0, 7]}. It lands when its checks pass."
    page.body.should contain "build"
    page.body.should_not contain "Land V-1"

    Web.post(ben, "/acme/reviews/1/landing/cancel").location.should eq "/acme/reviews/1"
    entry(review).state.should eq LandingEntry::CANCELLED
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    after = Web.get(ben, "/acme/reviews/1")
    after.body.should contain "V-1 was taken out of the landing queue."
    after.body.should contain "Land V-1"

    # The commit that was being tested passes afterwards: nothing lands.
    Vintage::Landing::Checks.record(scene.repository, tip, "build", Check::PASSED)
    Vintage::Background.land(scene.repository.id.not_nil!)
    status(review).should eq Review::OPEN
    scene.workshop.tip("main").should_not eq tip
  end

  it "says why a review did not land and offers to try again" do
    scene = scene(ci: false)
    review = opened(scene)
    approve(scene, review)
    ben = Web.signed_in_as(scene.ben)
    Web.post(ben, "/acme/reviews/1/landing")
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
    Vintage::Landing::Checks.record(scene.repository, tip, "unit", Check::FAILED, "2 examples failed")
    Vintage::Background.land(scene.repository.id.not_nil!)

    page = Web.get(ben, "/acme/reviews/1")
    page.body.should contain "Did not land"
    page.body.should contain "The check unit failed on #{tip[0, 7]}."
    page.body.should contain "2 examples failed"
    page.body.should contain "Try landing again"
    status(review).should eq Review::OPEN
  end

  it "refuses someone who can only read the repository, and shows them no button" do
    scene = scene()
    Vintage::Hosts.current = ReadersHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ben"])
    review = opened(scene)
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ana).should_not be_nil
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/reviews/1").body.should_not contain %(action="/acme/reviews/1/landing")
    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    Web.get(ben, "/acme/reviews/1").body.should contain "Landing needs write access to acme/platform on GitHub."

    Web.post(ben, "/acme/reviews/1/landing/cancel").status_code.should eq 303
    Web.get(ben, "/acme/reviews/1").body.should contain "Changing the queue needs write access to acme/platform on GitHub."
  end

  it "does not offer landing where it is off, and refuses a request sent anyway" do
    scene = scene(landing: false)
    review = opened(scene)
    approve(scene, review)
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/reviews/1").body.should_not contain %(action="/acme/reviews/1/landing")
    Web.post(ben, "/acme/reviews/1/landing").status_code.should eq 303
    Web.get(ben, "/acme/reviews/1").body.should contain "Landing through Vintage is off for acme/platform"
    LandingEntry.count.should eq 0
  end

  it "answers 404 to a member of another organization and sends a visitor to sign in" do
    scene = scene()
    review = opened(scene)
    approve(scene, review)
    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve], repositories: ["platform"])
    outsider = Web.signed_in_as(eve)

    Web.post(outsider, "/acme/reviews/1/landing").status_code.should eq 404
    Web.post(outsider, "/acme/reviews/1/landing/cancel").status_code.should eq 404
    Web.get(outsider, "/acme/landing").status_code.should eq 404
    Web.get(outsider, "/acme/landing/platform").status_code.should eq 404
    Web.get(outsider, "/acme/events/landing").status_code.should eq 404
    Web.get(outsider, "/globex/landing/docs").status_code.should eq 404
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil

    visitor = Web.client
    Web.get(visitor, "/acme/landing/platform").location.should eq "/login"
    Web.post(visitor, "/acme/reviews/1/landing").location.should eq "/login"
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
  end
end

describe "the landing pages" do
  it "show every repository with its queue, and one repository's commits, queue and activity" do
    scene = scene(ci: false)
    first = opened(scene, "greeting", "Greet people")
    second = opened(scene, "farewell", "Say goodbye")
    approve(scene, first)
    approve(scene, second)
    Vintage::Landing::Queue.request(scene.organization, Review.find!(first.id.not_nil!), scene.repository, "@ben")
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
    Vintage::Landing::Checks.record(scene.repository, tip, "unit", Check::FAILED)
    Vintage::Background.land(scene.repository.id.not_nil!)
    Vintage::Landing::Queue.request(scene.organization, Review.find!(second.id.not_nil!), scene.repository, "@ben")
    ben = Web.signed_in_as(scene.ben)

    all = Web.get(ben, "/acme/landing")
    all.status_code.should eq 200
    all.body.should contain %(href="/acme/landing/platform")
    all.body.should contain "1 under test"
    all.body.should contain "1 stopped"
    all.body.should contain "Greet people"
    all.body.should contain "The check unit failed on #{tip[0, 7]}."
    all.body.should contain "Landing is off, review only"
    all.body.should contain %(data-events="/acme/events/landing")

    one = Web.get(ben, "/acme/landing/platform")
    one.status_code.should eq 200
    one.body.should contain "Under test"
    one.body.should contain "Say goodbye"
    one.body.should contain "Did not land"
    one.body.should contain "V-1 was queued by @ben."
    one.body.should contain "V-1 did not land. The check unit failed on #{tip[0, 7]}."
    one.body.should contain "Start"
    one.body.should_not contain "Landing settings"

    Web.get(ben, "/acme/landing/nowhere").status_code.should eq 404
  end

  it "set a change the branch already has apart from what did not land" do
    scene = scene(ci: false)
    review = opened(scene, "greeting", "Greet people")
    approve(scene, review)
    # The same lines reach main another way.
    scene.workshop.commit("main", "Greet by hand", {"src/greeting.rb" => "puts :hello\n"})
    Vintage::Landing::Queue.request(scene.organization, Review.find!(review.id.not_nil!), scene.repository, "@ben")

    entry(review).failure.should eq "Nothing is left to land: main already has this change."
    ben = Web.signed_in_as(scene.ben)
    all = Web.get(ben, "/acme/landing").body
    all.should contain %(id="already-title">Already there</h2>)
    all.should_not contain "1 stopped"
    all.should_not contain %(id="stopped-title")
    one = Web.get(ben, "/acme/landing/platform").body
    one.should contain %(id="already-title">Already there</h2>)
    one.should_not contain %(id="stopped-title")
    page = Web.get(ben, "/acme/reviews/1").body
    page.should contain "Already on main</a></li>"
    page.should_not contain "See why it stopped"
    page.should_not contain "Did not land"
    Web.get(ben, "/acme/inbox").body.should contain "Already on main"
  end

  it "hide a repository the viewer cannot read" do
    scene = scene()
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ben"])
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/landing/platform").status_code.should eq 404
    Web.get(ben, "/acme/landing").body.should_not contain %(href="/acme/landing/platform")
  end
end

describe "landing settings of a repository" do
  it "let an owner turn landing on, choose what it waits for and name the checks" do
    dana = Fixtures.user("dana")
    scene = scene(landing: false, admins: [dana])
    owner = Web.signed_in_as(dana)

    page = Web.get(owner, "/acme/settings/repositories")
    page.body.should contain %(action="/acme/settings/repositories/platform/landing")
    page.body.should contain "What landing needs on GitHub"

    saved = Web.post(owner, "/acme/settings/repositories/platform/landing",
      {"landing" => "on", "ci" => "checks", "required_checks" => "unit\n lint \n\nunit\n"})
    saved.status_code.should eq 303
    saved.location.should eq "/acme/settings/repositories"
    repository = Repository.find!(scene.repository.id.not_nil!)
    repository.landing_enabled.should be_true
    repository.ci_mode.should eq "checks"
    repository.required_check_names.should eq ["unit", "lint"]
    Web.get(owner, "/acme/settings/repositories").body.should contain "acme/platform lands through Vintage."

    Web.post(owner, "/acme/settings/repositories/platform/landing", {"ci" => "none", "required_checks" => ""})
    repository = Repository.find!(scene.repository.id.not_nil!)
    repository.landing_enabled.should be_false
    repository.waits_for_checks?.should be_false
    Web.get(owner, "/acme/settings/repositories").body.should contain "Landing is off for acme/platform."
  end

  it "turn landing on and off from the row's switch and keep the other settings" do
    dana = Fixtures.user("dana")
    scene = scene(landing: false, admins: [dana])
    owner = Web.signed_in_as(dana)
    Web.post(owner, "/acme/settings/repositories/platform/landing", {"ci" => "checks", "bisect" => "on", "required_checks" => "unit\nlint"}).status_code.should eq 303

    {"on" => "true", "" => "false"}.each do |sent, checked|
      page = Web.get(owner, "/acme/settings/repositories").body
      switch = page[/<div class="repo-quick">\s*<form action="[^"]*\/platform\/landing".*?<\/form>/m]
      fields = switch.scan(/<input type="hidden" name="(landing|ci|bisect)" value="([^"]*)">/).to_h { |found| {found[1], found[2]} }
      fields["required_checks"] = switch[/<textarea[^>]*>(.*?)<\/textarea>/m, 1]
      fields["landing"].should eq sent
      Web.post(owner, "/acme/settings/repositories/platform/landing", fields).status_code.should eq 303

      repository = Repository.find!(scene.repository.id.not_nil!)
      repository.landing_enabled.should eq(sent == "on")
      repository.bisect_enabled.should be_true
      repository.required_check_names.should eq ["unit", "lint"]
      Web.get(owner, "/acme/settings/repositories").body.should contain %(role="switch" aria-checked="#{checked}" aria-label="Land platform through Vintage")
    end

    Web.get(Web.signed_in_as(scene.ben), "/acme/settings/repositories").body.should_not contain %(role="switch")
  end

  it "refuse a member who is not an owner, an unknown mode, too many checks and an unknown repository" do
    dana = Fixtures.user("dana")
    scene = scene(landing: false, admins: [dana])

    member = Web.signed_in_as(scene.ben)
    Web.get(member, "/acme/settings/repositories").body.should_not contain %(/platform/landing")
    Web.post(member, "/acme/settings/repositories/platform/landing", {"landing" => "on", "ci" => "checks"}).status_code.should eq 403
    Repository.find!(scene.repository.id.not_nil!).landing_enabled.should be_false

    owner = Web.signed_in_as(dana)
    Web.post(owner, "/acme/settings/repositories/platform/landing", {"landing" => "on", "ci" => "sometimes"}).status_code.should eq 422
    many = (1..21).map { |n| "check-#{n}" }.join("\n")
    Web.post(owner, "/acme/settings/repositories/platform/landing", {"landing" => "on", "ci" => "checks", "required_checks" => many})
    Web.get(owner, "/acme/settings/repositories").body.should contain "Name at most 20 checks."
    Repository.find!(scene.repository.id.not_nil!).landing_enabled.should be_false
    Web.post(owner, "/acme/settings/repositories/nowhere/landing", {"landing" => "on", "ci" => "checks"}).status_code.should eq 404
  end
end

describe "what GitHub says about a commit under test" do
  it "lands the batch when its check run passes, and not for a check on another commit" do
    Fixtures.app
    scene = scene(ci: false)
    review = opened(scene)
    approve(scene, review)
    Vintage::Landing::Queue.request(scene.organization, Review.find!(review.id.not_nil!), scene.repository, "@ben")
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
    repository = {id: scene.repository.github_id}

    deliver("check_run", {action: "created", repository: repository,
                          check_run: {name: "unit", head_sha: tip, status: "in_progress", conclusion: nil}}).accepted?.should be_true
    Check.find_by!(sha: tip, name: "unit").state.should eq Check::PENDING
    status(review).should eq Review::OPEN

    deliver("check_run", {action: "completed", repository: repository,
                          check_run: {name: "unit", head_sha: "a" * 40, status: "completed", conclusion: "success"}})
    status(review).should eq Review::OPEN

    deliver("check_run", {action: "completed", repository: repository,
                          check_run: {name: "unit", head_sha: tip, status: "completed", conclusion: "success"}})
    status(review).should eq Review::LANDED
    scene.workshop.tip("main").should eq tip
  end

  it "reads a commit status too, and a failed one stops the landing with its description" do
    Fixtures.app
    scene = scene(ci: false)
    review = opened(scene)
    approve(scene, review)
    Vintage::Landing::Queue.request(scene.organization, Review.find!(review.id.not_nil!), scene.repository, "@ben")
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!

    deliver("status", {sha: tip, context: "ci/build", state: "failure", description: "exit status 2",
                       repository: {id: scene.repository.github_id}}).accepted?.should be_true
    entry(review).state.should eq LandingEntry::FAILED
    entry(review).failure.not_nil!.should contain "The check ci/build failed on #{tip[0, 7]}."
    entry(review).failure.not_nil!.should contain "exit status 2"
    status(review).should eq Review::OPEN
    scene.workshop.tip("main").should_not eq tip
  end

  it "ignores a check for a repository it does not know, or without a commit id" do
    Fixtures.app
    scene = scene(ci: false)

    deliver("status", {sha: "b" * 40, context: "ci", state: "success", repository: {id: 424_242}})
    deliver("status", {sha: "main; rm", context: "ci", state: "success", repository: {id: scene.repository.github_id}})
    Check.count.should eq 0
  end
end

# Lands `review` with a passing check on the commit that was tested, and returns that commit.
private def land(scene : Scene, review : Review) : String
  Vintage::Landing::Queue.request(scene.organization, Review.find!(review.id.not_nil!), scene.repository, "@ben")
  tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
  Vintage::Landing::Checks.record(scene.repository, tip, "unit", Check::PASSED)
  Vintage::Background.land(scene.repository.id.not_nil!)
  status(review).should eq Review::LANDED
  tip
end

describe "a default branch that starts failing" do
  it "names the commit it started with, and a revert is a review that lands like any other" do
    Fixtures.app
    scene = scene(ci: false)
    # Without bisect, which would open this revert by itself (spec/services/landing/bisect_spec.cr).
    scene.repository.bisect_enabled = false
    scene.repository.save!
    first = opened(scene, "greeting", "Greet people")
    approve(scene, first)
    good = land(scene, first)
    second = opened(scene, "farewell", "Say goodbye")
    approve(scene, second)
    bad = land(scene, second)
    ben = Web.signed_in_as(scene.ben)
    Web.get(ben, "/acme/landing/platform").body.should_not contain "main is failing"

    deliver("status", {sha: bad, context: "smoke", state: "failure", repository: {id: scene.repository.github_id}})
    deliver("status", {sha: bad, context: "smoke", state: "failure", repository: {id: scene.repository.github_id}})
    Vintage::Landing::Feed.recent(scene.repository).count(&.line.==("main is failing: the check smoke failed on #{bad[0, 7]}.")).should eq 1

    page = Web.get(ben, "/acme/landing/platform")
    page.body.should contain "main is failing"
    page.body.should contain "It started failing with #{bad[0, 7]}."
    page.body.should contain %(action="/acme/landing/platform/reverts")
    page.body.should contain %(name="sha" value="#{bad}")
    page.body.should_not contain %(name="sha" value="#{good}")
    Web.get(ben, "/acme/landing").body.should contain "main is failing"

    reverted = Web.post(ben, "/acme/landing/platform/reverts", {"sha" => bad})
    reverted.status_code.should eq 303
    reverted.location.should eq "/acme/reviews/3"
    review = Review.find_by!(number: 3)
    review.title.should eq %(Revert "Say goodbye (V-2)")
    review.source_ref.should eq "vintage/revert/#{bad[0, 12]}"
    review.author_name.should eq "ben"
    review.land_requested_by.should eq "@ben"
    shown = Web.get(ben, "/acme/reviews/3")
    shown.body.should contain "V-3 reverts #{bad[0, 7]}."
    shown.body.should contain "Takes #{bad[0, 7]} back out of main."
    shown.body.should contain "src/farewell.rb"

    # Asking twice gives the same review.
    Web.post(ben, "/acme/landing/platform/reverts", {"sha" => bad}).location.should eq "/acme/reviews/3"
    Review.count.should eq 3

    # It needs an approval and its checks, like any change, and then the file is gone from main.
    status(review).should eq Review::OPEN
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ana)
    tip = LandingBatch.find_by!(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!
    scene.workshop.tip("main").should eq bad
    Vintage::Landing::Checks.record(scene.repository, tip, "unit", Check::PASSED)
    Vintage::Background.land(scene.repository.id.not_nil!)
    status(review).should eq Review::LANDED
    files = Vintage::Git::Command.run(["ls-tree", "-r", "--name-only", "main"], dir: scene.workshop.path)
    files.should contain "src/greeting.rb"
    files.should_not contain "src/farewell.rb"
    Web.get(ben, "/acme/landing/platform").body.should_not contain "It started failing"
  end

  it "lists every commit CI did not test when it cannot tell which one broke it" do
    scene = scene(ci: false)
    first = opened(scene, "greeting", "Greet people")
    approve(scene, first)
    land(scene, first)
    scene.workshop.commit("main", "Pushed without a review", {"NOTES.md" => "one\n"})
    tip = scene.workshop.commit("main", "Pushed again", {"NOTES.md" => "two\n"})
    Vintage::Git::Mirror.for(scene.repository).fetch(Vintage::Hosts.current.remote(scene.organization, scene.repository))
    Vintage::Landing::Checks.record(scene.repository, tip, "unit", Check::FAILED)

    page = Web.get(Web.signed_in_as(scene.ben), "/acme/landing/platform")
    page.body.should contain "It started failing somewhere in these 2 commits. CI did not run on each of them."
    page.body.should contain "Pushed without a review"
    page.body.scan(%(action="/acme/landing/platform/reverts")).size.should eq 2
  end

  it "refuses a revert that conflicts, a commit that is not on the branch, a reader and a stranger" do
    scene = scene(ci: false)
    first = opened(scene, "greeting", "Greet people")
    approve(scene, first)
    landed = land(scene, first)
    scene.workshop.commit("main", "Greet louder", {"src/greeting.rb" => "puts :HELLO\n"})
    ben = Web.signed_in_as(scene.ben)

    Web.post(ben, "/acme/landing/platform/reverts", {"sha" => landed}).location.should eq "/acme/landing/platform"
    Web.get(ben, "/acme/landing/platform").body.should contain "Reverting #{landed[0, 7]} conflicts with later changes in src/greeting.rb."
    Web.post(ben, "/acme/landing/platform/reverts", {"sha" => "c" * 40}).location.should eq "/acme/landing/platform"
    Web.get(ben, "/acme/landing/platform").body.should contain "ccccccc is not among the newest 30 commits of main."
    Web.post(ben, "/acme/landing/platform/reverts", {"sha" => "main"}).status_code.should eq 422
    Review.count.should eq 1

    Vintage::Hosts.current = ReadersHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ana"])
    # ana was told that her change landed, so her access is remembered: GitHub is asked again.
    Azu.cache.clear
    reader = Web.signed_in_as(scene.ana)
    Web.post(reader, "/acme/landing/platform/reverts", {"sha" => landed}).location.should eq "/acme/landing/platform"
    Web.get(reader, "/acme/landing/platform").body.should contain "Reverting needs write access to acme/platform on GitHub."

    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve])
    Web.post(Web.signed_in_as(eve), "/acme/landing/platform/reverts", {"sha" => landed}).status_code.should eq 404
    Review.count.should eq 1
  end
end
