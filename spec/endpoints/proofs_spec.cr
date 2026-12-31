require "../spec_helper"
require "../support/web"

private EXPECT = Vintage::Hosts::Local::EXPECT_FILE

private record Scene, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

# acme/platform, whose policy asks for a proof, and whose main says "helo" in src/greet.rb.
private def scene : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  organization.policy = "rules:\n  - name: prove-it\n    require: {proof: true}\n"
  organization.save!
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
  Scene.new(organization, ana, ben, repository, workshop)
end

# ana's review of `files` on the branch "fix", proved as a fix with the local CI's test file.
private def proved(scene : Scene, files : Hash(String, String?)) : Review
  scene.workshop.commit("fix", "Fix the greeting", files, from: "main")
  review = Vintage::Reviews::Submit.new.open(scene.repository, Fixtures.author(scene.ana), "Fix the greeting", "fix").review
  Vintage::Proofs.declare(review, Vintage::Proofs.declaration("fix", [EXPECT]))
  Vintage::Proofs.start(review, Vintage::Landing::Queue.target(review).not_nil!)
  Review.find!(review.id.not_nil!)
end

describe "proofs on the pages" do
  it "shows a proved fix on the review page, in the inbox and, once landed, in Insights" do
    scene = scene()
    review = proved(scene, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})
    ben = Web.signed_in_as(scene.ben)

    page = Web.get(ben, "/acme/reviews/1").body
    page.should contain %(id="proof-title">Proof</h2>)
    page.should contain %(<span class="chip ok">Proved</span>)
    page.should contain "A fix, shown by its tests:"
    page.should contain EXPECT
    page.should contain "Without the change"
    page.should contain "Failed, as it should"
    page.should contain "Passed, as it should"
    page.should contain "The tests fail without the change and pass with it."
    page.should contain "Proved. The tests fail without the change and pass with it."
    Web.get(ben, "/acme/inbox").body.should contain %(<span class="t-ok">Proved</span>)

    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ben)
    Vintage::Landing::Queue.request(scene.organization, review, scene.repository, "ben")
    Vintage::Background.land(scene.repository.id.not_nil!)
    Review.find!(review.id.not_nil!).status.should eq Review::LANDED
    Web.get(ben, "/acme/insights").body.should contain "landed proved <span class=\"muted\">(100% of those landed)</span>"
  end

  it "shows a proof that failed, keeps the review waiting for it, and tells its owner" do
    scene = scene()
    # The test passes on main already: it shows nothing about the change.
    scene.workshop.commit("main", "Fixed already", {"src/greet.rb" => "puts \"hello\"\n"})
    proved(scene, {EXPECT => "expect src/greet.rb contains hello\n"})
    Vintage::Reviews::Approve.give(Review.find_by!(number: 1), Vintage::Landing::Queue.target(Review.find_by!(number: 1)).not_nil!, scene.ben)

    page = Web.get(Web.signed_in_as(scene.ben), "/acme/reviews/1").body
    page.should contain %(<span class="chip hi">Not proved</span>)
    page.should contain "Passed: it should fail"
    page.should contain "The tests pass without the change, so they do not show what it fixes."
    page.should contain "Waiting for a proof"
    Web.get(Web.signed_in_as(scene.ben), "/acme/inbox").body.should contain %(<span class="pill to-blocked" title="Not proved"><span class="clip" aria-hidden="true">Proof failed</span>)

    # The owner is told, and the row kept for the organization's channel; ben, who approved, is not.
    told = Notification.where(kind: Vintage::Notify::UNPROVED).all.reject { |row| row.github_user_id == Notification::CHANNEL }
    told.map(&.github_user_id).should eq [scene.ana.github_id]
    told.first.line.should eq "v1 of V-1 was not proved: Fix the greeting. The tests pass without the change, so they do not show what it fixes."
    Web.get(Web.signed_in_as(scene.ana), "/acme/for-you").body.should contain "Not proved"
  end

  it "says who took the agent's repair back when the review was closed" do
    scene = scene()
    agent, _token = Fixtures.agent(scene.organization, scene.ana)
    # The test passes on main already, so the proof fails and the agent is asked to repair it.
    scene.workshop.commit("main", "Fixed already", {"src/greet.rb" => "puts \"hello\"\n"})
    scene.workshop.commit("fix", "Test", {EXPECT => "expect src/greet.rb contains hello\n"}, from: "main")
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "fix", "Fix the greeting",
      proof: Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [EXPECT])))
    ben = Web.signed_in_as(scene.ben)
    Web.get(ben, "/acme/reviews/1").body.should contain "repairs it when it connects"

    Web.post(ben, "/acme/reviews/1/close").status_code.should eq 303

    page = Web.get(ben, "/acme/reviews/1").body
    page.should contain "Withdrawn by @ben."
    page.should_not contain "could not repair it"
  end
end
