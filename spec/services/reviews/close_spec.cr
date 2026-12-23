require "../../spec_helper"

private record Bench, agent : Agent, reviewer : Agent, person : User, review : Review, other : Review do
  def instruct(review : Review, text : String) : AgentTask
    revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
    thread = Vintage::Threads::Open.new.call(review, revision, Fixtures.author(person), text, instruct: true)
    AgentTask.find_by!(thread_id: thread.id.not_nil!)
  end

  def next_review : Int64?
    Vintage::Agents::Waiting.next(agent, Time::Span.zero).try(&.[0].review_id)
  end
end

# Two reviews an agent opened, and an agent of someone else, who may ask it to review them.
private def bench : Bench
  person, colleague = Fixtures.user("mchen"), Fixtures.user("jonas")
  organization = Fixtures.organization("acme", members: [person, colleague], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  agent, _token = Fixtures.agent(organization, person)
  reviewer, _token = Fixtures.agent(organization, colleague, "review-bot")
  author = Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id)
  review, other = %w[first second].map do |branch|
    workshop.commit(branch, "Change", {"#{branch}.txt" => "#{branch}\n"}, from: "main")
    Vintage::Reviews::Submit.new.open(repository, author, "The #{branch} change", branch).review
  end
  Bench.new(agent, reviewer, person, review, other)
end

# Leaves work of every kind on a review, ends it with the block, and looks at what became of the work.
private def ends_with_nothing_left(status : String, & : Review ->) : Nil
  bench = bench()
  held = bench.instruct(bench.review, "Keep the old name")
  bench.next_review.should eq bench.review.id
  waiting = bench.instruct(bench.review, "And say why")
  asked = Vintage::Agents::Reviewers.request(bench.review, bench.reviewer, "jonas")
  elsewhere = bench.instruct(bench.other, "Shorten the title")

  yield Review.find!(bench.review.id.not_nil!)

  Review.find!(bench.review.id.not_nil!).status.should eq status
  [held, waiting, asked].each do |task|
    left = AgentTask.find!(task.id.not_nil!)
    left.state.should eq AgentTask::FAILED
    left.failure.should eq "Withdrawn by @ana."
    left.finished_at.should_not be_nil
  end
  # The agent goes on with its other review, and nobody is told that it gave up.
  AgentTask.find!(elsewhere.id.not_nil!).state.should eq AgentTask::QUEUED
  bench.next_review.should eq bench.other.id
  Vintage::Agents::Tasks.claim(bench.reviewer.id.not_nil!).should be_nil
  Notification.where(kind: Vintage::Notify::AGENT_STUCK).count.should eq 0
end

describe Vintage::Reviews::Close do
  it "takes back the work agents had on a review that is closed" do
    ends_with_nothing_left(Review::CLOSED) { |review| Vintage::Reviews::Close.run(review, "ana") }
  end

  it "takes back the work agents had on a review that was merged on GitHub" do
    ends_with_nothing_left(Review::LANDED) { |review| Vintage::Reviews::Close.merged_elsewhere(review, "ana") }
  end

  it "leaves the work withdrawn when the review is opened again" do
    bench = bench()
    task = bench.instruct(bench.review, "Keep the old name")
    review = Review.find!(bench.review.id.not_nil!)
    Vintage::Reviews::Close.run(review, "ana")
    Vintage::Reviews::Close.reopen(review)

    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::FAILED
    bench.next_review.should be_nil
    bench.instruct(review, "Keep the old name, please")
    bench.next_review.should eq review.id
  end
end
