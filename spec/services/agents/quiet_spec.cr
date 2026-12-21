require "../../spec_helper"

private record Quietly, mchen : User, jonas : User, agent : Agent, review : Review

# A review opened by mchen's agent, with an instruction from jonas waiting for it.
private def quietly : Quietly
  mchen = Fixtures.user("mchen")
  jonas = Fixtures.user("jonas")
  organization = Fixtures.organization("acme", members: [mchen, jonas], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  agent, _token = Fixtures.agent(organization, mchen)
  Vintage::Agents::Operations.new(agent).submit("acme/platform", "work", "Tidy the app")
  review = Review.find_by!(organization_id: organization.id.not_nil!, number: 1)
  revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
  Vintage::Threads::Open.new.call(review, revision, Fixtures.author(jonas), "Keep the old name", instruct: true)
  Quietly.new(mchen, jonas, agent, review)
end

# Makes the task look as if the agent last said something `ago`.
private def silent(task : AgentTask, ago : Time::Span) : Time
  now = Time.utc
  AgentTask.where(id: task.id.not_nil!).update_all(updated_at: now - ago)
  now
end

private def stuck(user : User) : Array(String)
  Notification.where(github_user_id: user.github_id.not_nil!, kind: "agent_stuck").all.map(&.line)
end

describe Vintage::Agents::Quiet do
  it "waits again while the agent has said something lately" do
    world = quietly
    task = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    now = silent(task, 10.minutes)

    Vintage::Agents::Quiet.check(task.id.not_nil!, now, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Again
    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::CLAIMED
  end

  it "puts quiet work back in the queue once, where the agent can pick it up again" do
    world = quietly
    task = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    Vintage::Agents::Tasks.progress(task, "Reading src/app.rb")
    now = silent(task, 31.minutes)

    Vintage::Agents::Quiet.check(task.id.not_nil!, now, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Released
    back = AgentTask.find!(task.id.not_nil!)
    back.state.should eq AgentTask::QUEUED
    back.claimed_at.should be_nil
    back.progress.should be_nil
    back.releases.should eq 1
    stuck(world.mchen).should be_empty

    again = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    again.id.should eq task.id
    Vintage::Agents::Watch.id(again).should eq "agent-task-#{task.id}-1"
  end

  it "fails work the agent went quiet on twice, and tells its supervisor" do
    world = quietly
    task = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    Vintage::Agents::Quiet.check(task.id.not_nil!, silent(task, 31.minutes), 30.minutes)
    Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!

    Vintage::Agents::Quiet.check(task.id.not_nil!, silent(task, 31.minutes), 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Failed
    failed = AgentTask.find!(task.id.not_nil!)
    failed.state.should eq AgentTask::FAILED
    failed.failure.should eq "went quiet"
    stuck(world.mchen).should eq ["refactor-bot went quiet on a task for V-1 twice: it was handed back once, and it has failed now."]
    stuck(world.jonas).should be_empty
  end

  it "leaves work alone that the agent finished in the meantime" do
    world = quietly
    task = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    Vintage::Agents::Tasks.finish(task)

    Vintage::Agents::Quiet.check(task.id.not_nil!, Time.utc + 1.day, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Over
    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::DONE
    Vintage::Agents::Quiet.check(0_i64).should eq Vintage::Agents::Quiet::Outcome::Over
  end

  it "takes a batch back together, and fails it with one notification" do
    world = quietly
    revision = Revision.find_by!(review_id: world.review.id.not_nil!, number: 1)
    first = AgentTask.where(review_id: world.review.id.not_nil!).first!
    Vintage::Threads::Open.new.call(world.review, revision, Fixtures.author(world.jonas), "And add a test", instruct: true)
    batch = ReviewBatch.new(world.review.id.not_nil!, "jonas")
    batch.save!
    AgentTask.where(review_id: world.review.id.not_nil!).update_all(batch_id: batch.id)
    lead = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    lead.id.should eq first.id
    held = Vintage::Agents::Tasks.batch(lead)
    held.size.should eq 2
    # News on the second task counts for the batch.
    now = silent(lead, 31.minutes)
    Vintage::Agents::Quiet.check(lead.id.not_nil!, now, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Again

    AgentTask.where(review_id: world.review.id.not_nil!).update_all(updated_at: now - 31.minutes)
    Vintage::Agents::Quiet.check(lead.id.not_nil!, now, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Released
    AgentTask.where(review_id: world.review.id.not_nil!, state: AgentTask::QUEUED).count.should eq 2

    Vintage::Agents::Tasks.claim(world.agent.id.not_nil!)
    AgentTask.where(review_id: world.review.id.not_nil!).update_all(updated_at: now - 31.minutes)
    Vintage::Agents::Quiet.check(lead.id.not_nil!, now, 30.minutes).should eq Vintage::Agents::Quiet::Outcome::Failed
    AgentTask.where(review_id: world.review.id.not_nil!, state: AgentTask::FAILED).count.should eq 2
    stuck(world.mchen).size.should eq 1
  end

  it "is asked to watch every claim" do
    world = quietly
    Vintage::Background.watched.clear
    task = Vintage::Agents::Tasks.claim(world.agent.id.not_nil!).not_nil!
    Vintage::Background.watched.should eq [task.id.not_nil!]
  end
end
