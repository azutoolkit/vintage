require "../../spec_helper"
require "openssl/hmac"

private record Scene, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

# acme/platform with landing on and one landed change that passed. `ci: true` lets the local host answer for CI.
private def scene(ci : Bool = false) : Scene
  Fixtures.app
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: ci)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  Scene.new(organization, ana, ben, repository, Fixtures.seeded(repository))
end

# Lands a change of `author` with a passing check, and returns the commit it became.
private def landed(scene : Scene, branch : String, author : Vintage::Reviews::Author? = nil) : String
  scene.workshop.commit(branch, "Add #{branch}", {"src/#{branch}.rb" => "puts :#{branch}\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(scene.repository, author || Fixtures.author(scene.ana), "Add #{branch}", branch).review
  Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ben)
  Vintage::Landing::Queue.request(scene.organization, Review.find!(review.id.not_nil!), scene.repository, "@ben")
  # Where the host answers for CI, the change has landed already.
  if batch = LandingBatch.find_by(repository_id: scene.repository.id.not_nil!, state: LandingBatch::TESTING)
    Vintage::Landing::Checks.record(scene.repository, batch.tip_sha.not_nil!, "unit", Check::PASSED)
    Vintage::Background.land(scene.repository.id.not_nil!)
  end
  Review.find!(review.id.not_nil!).status.should eq Review::LANDED
  LandingEntry.find_by!(review_id: review.id.not_nil!, state: LandingEntry::LANDED).landed_sha.not_nil!
end

# Commits pushed straight to main, which CI did not run on. Oldest first.
private def pushed(scene : Scene, count : Int32, files : Hash(Int32, Hash(String, String?)) = {} of Int32 => Hash(String, String?)) : Array(String)
  shas = (1..count).map do |n|
    scene.workshop.commit("main", "Direct push #{n}", files[n]? || {"notes/#{n}.md" => "#{n}\n"} of String => String?)
  end
  Vintage::Git::Mirror.for(scene.repository).fetch(Vintage::Hosts.current.remote(scene.organization, scene.repository))
  shas
end

private def deliver(scene : Scene, sha : String, state : String, context : String = "unit") : Nil
  body = {sha: sha, context: context, state: state, repository: {id: scene.repository.github_id}}.to_json
  signature = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "hook-secret", body)}"
  Vintage::Webhooks::Receive.call(body, signature, Random::Secure.hex(8), "status")
end

private def bisection(scene : Scene) : Bisection
  Bisection.where(repository_id: scene.repository.id.not_nil!).order(id: :desc).first!
end

private def branch(scene : Scene, sha : String) : String
  Vintage::Landing::Bisect.branch(bisection(scene), sha)
end

private def feed(scene : Scene) : Array(String)
  Vintage::Landing::Feed.recent(scene.repository).map(&.line)
end

describe Vintage::Landing::Bisect do
  describe ".narrow" do
    it "finds any culprit among seven commits in at most three questions" do
      range = %w[c1 c2 c3 c4 c5 c6 c7]
      range.each do |culprit|
        left = range
        asked = 0
        while left.size > 1
          index = Vintage::Landing::Bisect.middle(left)
          # A commit fails when the culprit is at or below it.
          failed = range.index(left[index]).not_nil! >= range.index(culprit).not_nil!
          left = Vintage::Landing::Bisect.narrow(left, index, failed)
          asked += 1
        end
        left.should eq [culprit]
        asked.should be <= 3
      end
    end

    it "never asks about the last commit, which is known to fail" do
      Vintage::Landing::Bisect.middle(%w[a b]).should eq 0
      Vintage::Landing::Bisect.middle(%w[a b c]).should eq 1
      Vintage::Landing::Bisect.narrow(%w[a b], 0, false).should eq %w[b]
      Vintage::Landing::Bisect.narrow(%w[a b], 0, true).should eq %w[a]
    end
  end

  it "asks CI about the commits it did not run on, and opens the revert of the one it finds" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 7)

    deliver(scene, commits[6], "failure")
    found = bisection(scene)
    found.state.should eq Bisection::RUNNING
    found.candidates.should eq 7
    found.testing_sha.should eq commits[3]
    scene.workshop.tip(branch(scene, commits[3])).should eq commits[3]
    feed(scene).should contain "Bisect started: main fails, and CI did not run on 6 of the 7 commits since it last passed."

    page = Web.get(Web.signed_in_as(scene.ben), "/acme/landing/platform")
    page.body.should contain "Bisect is asking CI about #{commits[3][0, 7]}, commit 1 of this search. 7 of 7 commits can still be the one."
    page.body.should contain "Searching"

    # The fourth commit passes, so it is one of the three after it; the sixth fails, the fifth passes.
    deliver(scene, commits[3], "success")
    bisection(scene).testing_sha.should eq commits[5]
    scene.workshop.tip(branch(scene, commits[3])).should be_nil
    deliver(scene, commits[5], "failure")
    bisection(scene).testing_sha.should eq commits[4]
    Review.count.should eq 1
    deliver(scene, commits[4], "success")

    found = bisection(scene)
    found.state.should eq Bisection::FOUND
    found.culprit_sha.should eq commits[5]
    found.steps.should eq 3
    found.testing_sha.should be_nil
    scene.workshop.tip(branch(scene, commits[4])).should be_nil
    scene.workshop.tip(branch(scene, commits[5])).should be_nil

    review = Review.find!(found.revert_review_id.not_nil!)
    review.title.should eq %(Revert "Direct push 6")
    review.source_ref.should eq "vintage/revert/#{commits[5][0, 12]}"
    review.author_name.should eq "vintage"
    review.land_requested_by.should eq "Vintage"
    review.why.to_s.should contain "Bisect found that main started failing with it. Nobody asked for this revert: Vintage opened it."
    review.status.should eq Review::OPEN
    feed(scene).should contain "Bisect found that main started failing with #{commits[5][0, 7]}, after asking CI about 3 commits."
    feed(scene).should contain "#{review.label} reverts #{commits[5][0, 7]}, opened by Vintage."

    page = Web.get(Web.signed_in_as(scene.ben), "/acme/landing/platform")
    page.body.should contain "Bisect found it: main started failing with #{commits[5][0, 7]}."
    page.body.should contain %(<a class="link" href="/acme/reviews/#{review.number}">#{review.label} takes it back out</a>)

    # The revert is a review like any other: it waits for its approval and its checks.
    LandingEntry.where(review_id: review.id.not_nil!).count.should eq 0
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ana)
    LandingEntry.where(review_id: review.id.not_nil!).count.should eq 1
  end

  it "runs one search per failing commit, and none while one is running" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 3)

    deliver(scene, commits[2], "failure")
    deliver(scene, commits[2], "failure")
    deliver(scene, commits[2], "failure", context: "lint")
    Bisection.count.should eq 1
    bisection(scene).steps.should eq 1

    # Nothing answers: the search gives up, and the same failure does not start another.
    Vintage::Landing::Bisect.step(scene.repository, now: Time.utc + 30.minutes)
    bisection(scene).state.should eq Bisection::RUNNING
    Vintage::Landing::Bisect.step(scene.repository, now: Time.utc + 2.hours)
    stopped = bisection(scene)
    stopped.state.should eq Bisection::GAVE_UP
    stopped.reason.to_s.should eq "No check reported on #{commits[1][0, 7]} within 60 minutes. CI has to run on branches named vintage/landing/*."
    scene.workshop.tip(Vintage::Landing::Bisect.branch(stopped, commits[1])).should be_nil
    Review.count.should eq 1
    deliver(scene, commits[2], "failure", context: "smoke")
    Bisection.count.should eq 1

    page = Web.get(Web.signed_in_as(scene.ben), "/acme/landing/platform")
    page.body.should contain "Bisect could not tell which commit it was."
    page.body.should contain "Pick the commit to revert below."
    page.body.scan(%(action="/acme/landing/platform/reverts")).size.should eq 3
  end

  it "stops when the branch passes again" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 3)
    deliver(scene, commits[2], "failure")
    bisection(scene).testing_sha.should eq commits[1]

    fixed = pushed(scene, 1, {1 => {"notes/fix.md" => "fixed\n"} of String => String?}).first
    deliver(scene, fixed, "success")
    stopped = bisection(scene)
    stopped.state.should eq Bisection::CANCELLED
    stopped.reason.should eq "main passes again."
    scene.workshop.tip(Vintage::Landing::Bisect.branch(stopped, commits[1])).should be_nil
    Review.count.should eq 1
  end

  it "opens the revert at once when CI already says which commit it was" do
    scene = scene()
    good = landed(scene, "greeting")
    bad = landed(scene, "farewell")

    deliver(scene, bad, "failure", context: "smoke")
    found = bisection(scene)
    found.state.should eq Bisection::FOUND
    found.culprit_sha.should eq bad
    found.steps.should eq 0
    review = Review.find!(found.revert_review_id.not_nil!)
    review.title.should eq %(Revert "Add farewell (V-2)")
    review.why.to_s.should start_with "main started failing with it. Nobody asked for this revert"
    feed(scene).none?(&.starts_with?("Bisect")).should be_true
    Check.where(sha: good).count.should eq 1

    # ben asked for the landing that put it there, so ben is told, with the revert to open.
    told = Notification.where(github_user_id: scene.ben.github_id.not_nil!, kind: "red").all
    told.map(&.line).should contain "main started failing with #{bad[0, 7]}. #{review.label} takes it back out."
    told.find(&.line.includes?("takes it back out")).not_nil!.review_id.should eq review.id
  end

  it "tells the supervisor of the agent whose change it was, and the agent loses its trust" do
    scene = scene()
    agent, _token = Fixtures.agent(scene.organization, scene.ana)
    landed(scene, "greeting")
    culprit = landed(scene, "farewell", Vintage::Reviews::Author.new(Review::AGENT, agent.name, agent_id: agent.id))
    # CI never ran on the agent's commit, and a commit pushed on top of it fails.
    Vintage::Landing::Checks.forget(scene.repository, culprit)
    tip = pushed(scene, 1).first

    deliver(scene, tip, "failure")
    bisection(scene).testing_sha.should eq culprit
    AgentStrike.where(agent_id: agent.id.not_nil!).count.should eq 0
    deliver(scene, culprit, "failure")

    found = bisection(scene)
    found.state.should eq Bisection::FOUND
    found.culprit_sha.should eq culprit
    AgentStrike.where(agent_id: agent.id.not_nil!, kind: AgentStrike::RED).count.should eq 1
    line = "main started failing with #{culprit[0, 7]}. #{Review.find!(found.revert_review_id.not_nil!).label} takes it back out."
    [scene.ana, scene.ben].each do |person|
      Notification.where(github_user_id: person.github_id.not_nil!, kind: "red").all.map(&.line).should contain line
    end
  end

  it "says why when the revert cannot be built, and leaves the choice to a person" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 2, {
      1 => {"src/greeting.rb" => "puts :hello_there\n"} of String => String?,
      2 => {"src/greeting.rb" => "puts :hello_there_again\n"} of String => String?,
    })

    deliver(scene, commits[1], "failure")
    deliver(scene, commits[0], "failure")
    found = bisection(scene)
    found.state.should eq Bisection::FOUND
    found.culprit_sha.should eq commits[0]
    found.revert_review_id.should be_nil
    found.reason.to_s.should start_with "Its revert was not opened: Reverting #{commits[0][0, 7]} conflicts with later changes in src/greeting.rb."
    Review.count.should eq 1
    Web.get(Web.signed_in_as(scene.ben), "/acme/landing/platform").body.should contain "Its revert was not opened: Reverting"
  end

  it "does nothing for a repository that turned it off, or that does not wait for checks" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 3)

    scene.repository.bisect_enabled = false
    scene.repository.save!
    deliver(scene, commits[2], "failure")
    Bisection.count.should eq 0

    repository = Repository.find!(scene.repository.id.not_nil!)
    repository.bisect_enabled = true
    repository.ci_mode = Repository::NONE
    repository.save!
    deliver(scene, commits[2], "failure", context: "lint")
    Bisection.count.should eq 0
  end

  it "stops a running search when the repository turns it off" do
    scene = scene()
    landed(scene, "greeting")
    commits = pushed(scene, 3)
    deliver(scene, commits[2], "failure")
    repository = Repository.find!(scene.repository.id.not_nil!)
    repository.bisect_enabled = false
    repository.save!

    Vintage::Landing::Bisect.step(repository)
    bisection(scene).state.should eq Bisection::CANCELLED
    bisection(scene).reason.should eq "Bisect is turned off for acme/platform."
  end

  it "finds the commit in one go where the host answers for CI" do
    scene = scene(ci: true)
    landed(scene, "greeting")
    commits = pushed(scene, 5, {3 => {".vintage/local-ci" => "fail\n"} of String => String?})

    deliver(scene, commits[4], "failure", context: "local-ci")
    found = bisection(scene)
    found.state.should eq Bisection::FOUND
    found.culprit_sha.should eq commits[2]
    found.steps.should eq 2
    review = Review.find!(found.revert_review_id.not_nil!)
    review.title.should eq %(Revert "Direct push 3")
  end
end

describe "the landing settings of a repository" do
  it "turns bisect on and off" do
    Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
    olga = Fixtures.user("olga")
    organization = Fixtures.organization("acme", admins: [olga], repositories: ["platform"])
    owner = Web.signed_in_as(olga)

    Web.get(owner, "/acme/settings/repositories").body.should contain %(name="bisect" value="on" checked)
    Web.post(owner, "/acme/settings/repositories/platform/landing", {"landing" => "on", "ci" => "checks", "required_checks" => ""})
    Fixtures.repository(organization, "platform").bisect_enabled.should be_false
    Web.get(owner, "/acme/settings/repositories").body.should_not contain %(name="bisect" value="on" checked)
    Web.post(owner, "/acme/settings/repositories/platform/landing", {"landing" => "on", "ci" => "checks", "required_checks" => "", "bisect" => "on"})
    Fixtures.repository(organization, "platform").bisect_enabled.should be_true
  end
end
