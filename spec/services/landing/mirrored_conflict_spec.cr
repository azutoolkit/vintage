require "../../spec_helper"

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

private def pull(number : Int32) : Vintage::GitHub::PullRequest
  github.pulls["acme/platform"].find! { |pull| pull.number == number }
end

private def app(six : String) : String
  (1..12).map { |n| n == 6 ? six : "line #{n}" }.join("\n") + "\n"
end

private def fresh(review : Review) : Review
  Review.find!(review.id.not_nil!)
end

private def entry(review : Review) : LandingEntry
  LandingEntry.where(review_id: review.id.not_nil!).order(id: :desc).first!
end

# The run against the real GitHub of 2026-12-19, in the order it happened there: an agent's two reviews change
# the same line, both are approved and sent to land one right after the other, and CI answers later.
describe "Two reviews of the same line, mirrored as pull requests" do
  it "lands the first, says on the second pull request why it stopped, and lands the agent's repair once approved" do
    local = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: false)
    Vintage::Hosts.current = TokenHost.new(local)
    Fixtures.app
    ana = Fixtures.user("ana")
    ben = Fixtures.user("ben")
    organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
    repository = Fixtures.repository(organization, "platform")
    repository.pull_requests = true
    repository.landing_enabled = true
    repository.save!
    workshop = Vintage::Hosts::Workshop.for(local, repository)
    workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => app("line 6")})
    start = workshop.tip("main").not_nil!
    agent, _token = Fixtures.agent(organization, ana)
    operations = Vintage::Agents::Operations.new(agent)
    passes = ->(sha : String) do
      Vintage::Landing::Checks.record(repository, sha, "ci", Check::PASSED)
      Vintage::Background.land(repository.id.not_nil!)
    end

    workshop.commit("agent/six", "Spell out six", {"src/app.rb" => app("line six")}, from: "main")
    workshop.commit("agent/seis", "Six in Spanish", {"src/app.rb" => app("line seis")}, from: "main")
    operations.submit("acme/platform", "agent/six", "Spell out six")
    operations.submit("acme/platform", "agent/seis", "Six in Spanish")
    first = Review.find_by!(number: 1)
    second = Review.find_by!(number: 2)
    [first, second].each { |review| Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, ben) }

    # Both are sent to land. They touch the same file, so the first is tested alone and the second waits.
    Vintage::Landing::Queue.request(organization, fresh(first), repository, "ben")
    Vintage::Landing::Queue.request(organization, fresh(second), repository, "ben")
    entry(first).state.should eq LandingEntry::TESTING
    entry(second).state.should eq LandingEntry::QUEUED
    workshop.tip("main").should eq start
    pull(2).body.should_not contain "A landing was tried"

    # CI passes: the first lands as the tested commit. The second no longer merges, and is stopped without a
    # commit of its own ever being tested.
    tested = entry(first).merge_sha.not_nil!
    passes.call(tested)
    workshop.tip("main").should eq tested
    pull(1).state.should eq "closed"
    pull(1).body.should contain "Landed on `main` as `#{tested[0, 7]}`"
    stopped = entry(second)
    stopped.state.should eq LandingEntry::CONFLICT
    stopped.merge_sha.should be_nil
    LandingBatch.where(repository_id: repository.id.not_nil!).count.should eq 1
    pull(2).state.should eq "open"
    pull(2).body.should contain "Approved in Vintage."
    pull(2).body.should contain "A landing was tried and did not go through. It no longer merges into main: src/app.rb conflicts."
    task = AgentTask.find_by!(review_id: second.id.not_nil!)
    task.kind.should eq AgentTask::CONFLICT

    # Taking the approval back and giving it again rewrites the pull request and keeps the reason. It does not
    # try the same revision once more.
    Vintage::Reviews::Approve.withdraw(fresh(second), Vintage::Landing::Queue.target(second).not_nil!, ben)
    pull(2).body.should contain "Needs 1 approval"
    pull(2).body.should contain "A landing was tried and did not go through."
    Vintage::Reviews::Approve.give(fresh(second), Vintage::Landing::Queue.target(second).not_nil!, ben)
    pull(2).body.should contain "Approved in Vintage."
    pull(2).body.should contain "A landing was tried and did not go through."
    entry(second).id.should eq stopped.id

    # The agent rebases and pushes. Polling sees the push before the agent submits it: still one new revision.
    workshop.delete_branch("agent/seis")
    rebased = workshop.commit("agent/seis", "Six in Spanish", {"src/app.rb" => app("line seis")}, from: "main")
    github.change_pull("acme/platform", 2, &.copy_with(head_sha: rebased))
    Vintage::GitHub::Poll.new(github, Vintage::Hosts.current).repository(repository)
    operations.submit(review: 2, head: "agent/seis", answers: [task.id.not_nil!])
    Revision.where(review_id: second.id.not_nil!).order(number: :asc).all.map(&.label).should eq ["v1", "v2"]
    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::DONE
    pull(2).body.should contain "· v2 ·"
    pull(2).body.should contain "Needs 1 approval"
    pull(2).body.should_not contain "A landing was tried"
    workshop.tip("main").should eq tested

    # The request to land was kept: approving the repair is enough to have it tested and landed.
    Vintage::Reviews::Approve.give(fresh(second), Vintage::Landing::Queue.target(second).not_nil!, ben)
    entry(second).state.should eq LandingEntry::TESTING
    repaired = entry(second).merge_sha.not_nil!
    passes.call(repaired)
    fresh(second).status.should eq Review::LANDED
    workshop.tip("main").should eq repaired
    Vintage::Git::Command.run(["rev-parse", "main^"], dir: workshop.path).strip.should eq tested
    pull(2).state.should eq "closed"
    pull(2).body.should contain "Landed on `main` as `#{repaired[0, 7]}`"
    github.comments.map(&.[1]).should eq [1, 2]
  end
end
