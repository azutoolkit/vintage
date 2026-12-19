require "../../spec_helper"

private EXPECT = Vintage::Hosts::Local::EXPECT_FILE

private record Bench, organization : Organization, ana : User, repository : Repository, workshop : Vintage::Hosts::Workshop

# A repository whose main greets with a typo: src/greet.rb says "helo".
private def bench(ci : Bool = true, others : Array(User) = [] of User) : Bench
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: ci)
  ana = Fixtures.user("ana")
  organization = Fixtures.organization("acme", members: [ana] + others, repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
  Bench.new(organization, ana, repository, workshop)
end

# Opens a review of `files` on `branch` that says how it proves itself, and proves its first revision.
private def prove(bench : Bench, files : Hash(String, String?), kind : String = Proof::FIX,
                  tests : Array(String) = [EXPECT], branch : String = "fix") : Proof
  bench.workshop.commit(branch, "Fix the greeting", files, from: "main")
  review = Vintage::Reviews::Submit.new.open(bench.repository, Fixtures.author(bench.ana), "Fix the greeting", branch).review
  Vintage::Proofs.declare(review, Vintage::Proofs.declaration(kind, tests))
  revision = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!
  Vintage::Proofs.start(review, revision).not_nil!
  Proof.find!(Vintage::Proofs.of(revision).not_nil!.id.not_nil!)
end

private def proof_branches(bench : Bench) : Array(String)
  path = Vintage::Hosts.current.as(Vintage::Hosts::Local).path(bench.repository)
  Vintage::Git::Command.run(["for-each-ref", "--format=%(refname:short)", "refs/heads/vintage/"], dir: path).lines
end

describe Vintage::Proofs do
  it "proves a fix whose test fails without it and passes with it" do
    bench = bench()
    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})

    proof.state.should eq Proof::PROVED
    proof.reason.should eq "The tests fail without the change and pass with it."
    without = Vintage::Git::Mirror.for(bench.repository)
    without.file(proof.without_sha.not_nil!, "src/greet.rb").should eq "puts \"helo\"\n"
    without.file(proof.without_sha.not_nil!, EXPECT).should eq "expect src/greet.rb contains hello\n"
    without.file(proof.with_sha.not_nil!, "src/greet.rb").should eq "puts \"hello\"\n"
  end

  it "does not prove a fix whose test already passes without it" do
    bench = bench()
    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains puts\n"})

    proof.state.should eq Proof::UNPROVED
    proof.reason.should eq "The tests pass without the change, so they do not show what it fixes."
  end

  it "does not prove a fix that fails its own test, and says which check failed" do
    bench = bench()
    proof = prove(bench, {"src/greet.rb" => "puts \"hallo\"\n", EXPECT => "expect src/greet.rb contains hello\n"})

    proof.state.should eq Proof::UNPROVED
    proof.reason.should eq "The change fails its own tests: local-ci: src/greet.rb does not contain hello."
  end

  it "does not prove a fix with a test file the revision does not bring" do
    bench = bench()
    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n"}, tests: ["spec/greet_spec.rb"])

    proof.state.should eq Proof::UNPROVED
    proof.reason.not_nil!.should contain "spec/greet_spec.rb is not added or changed by this revision"
    proof.with_sha.should be_nil
  end

  it "proves a refactor that leaves the tests alone and passes them" do
    bench = bench()
    bench.workshop.commit("main", "Test", {EXPECT => "expect src/greet.rb contains puts\n"})
    proof = prove(bench, {"src/greet.rb" => "puts(\"helo\")\n"}, kind: Proof::REFACTOR, tests: [] of String)

    proof.state.should eq Proof::PROVED
    proof.without_sha.should be_nil
  end

  it "does not prove a refactor that changes a test" do
    bench = bench()
    proof = prove(bench, {"src/greet.rb" => "puts(\"helo\")\n", "spec/greet_spec.rb" => "it\n"}, kind: Proof::REFACTOR, tests: [] of String)

    proof.state.should eq Proof::UNPROVED
    proof.reason.should eq "It changes spec/greet_spec.rb: a refactor is proved by the tests as they were."
  end

  it "gives up when CI says nothing in time, and not before" do
    bench = bench(ci: false)
    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})
    proof.state.should eq Proof::TESTING
    proof_branches(bench).sort.should eq ["vintage/landing/proof-1-1-with", "vintage/landing/proof-1-1-without"]

    Vintage::Proofs::Step.new.run(proof, Time.utc + 1.minute)
    Proof.find!(proof.id.not_nil!).state.should eq Proof::TESTING

    Vintage::Proofs::Step.new.run(proof, Time.utc + Vintage::Landing::Orchestrator.timeout + 1.minute)
    ended = Proof.find!(proof.id.not_nil!)
    ended.state.should eq Proof::UNPROVED
    ended.reason.not_nil!.should start_with "No check reported on #{ended.with_sha.not_nil![0, 7]}"
    proof_branches(bench).should be_empty
  end

  it "decides once CI reports on both commits" do
    bench = bench(ci: false)
    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})
    Vintage::Landing::Checks.record(bench.repository, proof.with_sha.not_nil!, "ci", Check::PASSED)
    Vintage::Proofs.step(bench.repository)
    Proof.find!(proof.id.not_nil!).state.should eq Proof::TESTING

    Vintage::Landing::Checks.record(bench.repository, proof.without_sha.not_nil!, "ci", Check::FAILED)
    Vintage::Proofs.step(bench.repository)
    Proof.find!(proof.id.not_nil!).state.should eq Proof::PROVED
    proof_branches(bench).should be_empty
  end

  it "stops the proof of an earlier revision when a newer one is proved" do
    bench = bench(ci: false)
    first = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})
    review = Review.find!(first.review_id)
    bench.workshop.commit("fix", "Again", {"src/greet.rb" => "puts \"hello!\"\n"})
    Vintage::Reviews::Submit.new.revise(review, Fixtures.author(bench.ana), "fix")

    ended = Proof.find!(first.id.not_nil!)
    ended.state.should eq Proof::CANCELLED
    Proof.where(review_id: review.id.not_nil!, state: Proof::TESTING).count.should eq 1
  end

  it "keeps a change out of the landing queue until the proof its policy asks for is proved" do
    ben = Fixtures.user("ben")
    bench = bench(ci: false, others: [ben])
    bench.organization.policy = "rules:\n  - name: prove-it\n    require: {proof: true}\n"
    bench.organization.save!
    bench.repository.landing_enabled = true
    bench.repository.save!

    proof = prove(bench, {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"})
    review = Review.find!(proof.review_id)
    revision = Revision.find!(proof.revision_id)
    Vintage::Reviews::Approve.give(review, revision, ben)
    Vintage::Reviews::Standing.of(bench.organization, revision).not_nil!.waiting_for.should eq "a proof"
    Vintage::Landing::Queue.request(bench.organization, review, bench.repository, "ben")
      .should eq "V-1 lands as soon as it has its proof."
    LandingEntry.count.should eq 0
    Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), bench.repository).sentence
      .should eq "Lands as soon as it has its proof, asked by ben."

    Vintage::Landing::Checks.record(bench.repository, proof.with_sha.not_nil!, "ci", Check::PASSED)
    Vintage::Landing::Checks.record(bench.repository, proof.without_sha.not_nil!, "ci", Check::FAILED)
    Vintage::Proofs.step(bench.repository)

    Vintage::Reviews::Standing.of(bench.organization, revision).not_nil!.satisfied?.should be_true
    LandingEntry.where(review_id: review.id.not_nil!).count.should eq 1
    Notification.where(kind: Vintage::Notify::APPROVED).first!.line.should contain "has its approvals and its proof"
  end

  it "refuses a declaration that cannot be proved" do
    expect_raises(Vintage::Proofs::Refused, /“fix” or “refactor”/) { Vintage::Proofs.declaration("feature", [] of String) }
    expect_raises(Vintage::Proofs::Refused, /names the test files/) { Vintage::Proofs.declaration("fix", [] of String) }
    expect_raises(Vintage::Proofs::Refused, /give no `tests`/) { Vintage::Proofs.declaration("refactor", ["spec/a_spec.rb"]) }
    expect_raises(Vintage::Proofs::Refused, /does not look like a test file/) { Vintage::Proofs.declaration("fix", ["src/app.rb"]) }
    expect_raises(Vintage::Proofs::Refused, /not a file path/) { Vintage::Proofs.declaration("fix", ["spec/../etc/passwd_spec.rb"]) }
    expect_raises(Vintage::Proofs::Refused, /at most 20/) { Vintage::Proofs.declaration("fix", (1..21).map { |n| "spec/#{n}_spec.rb" }) }
    Vintage::Proofs.declaration("fix", [" spec/a_spec.rb", "spec/a_spec.rb"]).tests.should eq ["spec/a_spec.rb"]
  end
end
