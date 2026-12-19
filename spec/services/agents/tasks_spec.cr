require "../../spec_helper"

AGENT_ID = 77_i64

# A review opened by an agent, with one thread a person started.
private def setup
  person = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [person], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  agent = Vintage::Reviews::Author.new(Review::AGENT, "refactor-bot", nil, AGENT_ID)
  review = Vintage::Reviews::Submit.new.open(repository, agent, "Tidy the app", "work").review
  revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
  thread = Vintage::Threads::Open.new.call(review, revision, Fixtures.author(person), "Keep the old name", instruct: true)
  {person, review, revision, thread}
end

private def instruct(review, thread, person, text = "Again") : Comment
  Vintage::Threads::Open.new.reply(review, thread, Fixtures.author(person), text, instruct: true)
end

describe Vintage::Agents::Tasks do
  it "queues an instruction for the review's agent and hands it out once" do
    _person, review, _revision, thread = setup
    task = AgentTask.find_by!(thread_id: thread.id.not_nil!)
    task.state.should eq AgentTask::QUEUED
    task.agent_id.should eq AGENT_ID
    task.round.should eq 1
    task.instruction.should eq "Keep the old name"

    Vintage::Agents::Tasks.claim(999_i64).should be_nil
    claimed = Vintage::Agents::Tasks.claim(AGENT_ID).not_nil!
    claimed.id.should eq task.id
    claimed.state.should eq AgentTask::CLAIMED
    Vintage::Agents::Tasks.claim(AGENT_ID).should be_nil

    Vintage::Agents::Tasks.refusal(review, thread, true).should eq "refactor-bot has not answered the last instruction in this thread yet."
  end

  it "shows what the agent says while it works, and how it ended" do
    _person, _review, revision, thread = setup
    task = Vintage::Agents::Tasks.claim(AGENT_ID).not_nil!

    Vintage::Agents::Tasks.progress(task, "Reading  src/app.rb\nand its callers")
    AgentTask.find!(task.id.not_nil!).progress.should eq "Reading src/app.rb and its callers"

    Vintage::Agents::Tasks.finish(task, revision)
    done = AgentTask.find!(task.id.not_nil!)
    done.state.should eq AgentTask::DONE
    done.result_revision_id.should eq revision.id
    done.finished_at.should_not be_nil

    # A finished task takes nothing more.
    Vintage::Agents::Tasks.fail(done, "too late")
    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::DONE
    AgentTask.where(thread_id: thread.id.not_nil!).count.should eq 1
  end

  it "gives the agent three attempts in one thread, then hands the thread to a person" do
    person, review, _revision, thread = setup
    Vintage::Agents::Tasks.finish(Vintage::Agents::Tasks.claim(AGENT_ID).not_nil!)

    Vintage::Agents::Tasks.refusal(review, thread, true).should be_nil
    instruct(review, thread, person, "Not like that")
    Vintage::Agents::Tasks.fail(Vintage::Agents::Tasks.claim(AGENT_ID).not_nil!, "The tests do not pass")

    Vintage::Agents::Tasks.refusal(review, thread, true).should be_nil
    instruct(review, thread, person, "Try once more")
    AgentTask.where(thread_id: thread.id.not_nil!).order(id: :asc).all.map(&.round).should eq [1, 2, 3]
    Vintage::Agents::Tasks.finish(Vintage::Agents::Tasks.claim(AGENT_ID).not_nil!)

    Vintage::Agents::Tasks.refusal(review, thread, true).should eq "refactor-bot has had 3 attempts in this thread. A person takes it from here."
    # Another thread of the same review starts its own count.
    Vintage::Agents::Tasks.refusal(review, nil, true).should be_nil
  end

  it "refuses a review a person opened, a closed review and someone without write access" do
    person, review, _revision, thread = setup
    Vintage::Agents::Tasks.refusal(review, nil, false).should eq "Instructing refactor-bot needs write access to the repository on GitHub."

    review.status = Review::LANDED
    Vintage::Agents::Tasks.refusal(review, thread, true).should eq "V-1 is landed, so there is nothing left to change."

    review.status = Review::OPEN
    review.author_kind = Review::USER
    review.agent_id = nil
    Vintage::Agents::Tasks.refusal(review, nil, true).should eq "Only a review opened by an agent can be handed back to one."
    person.id.should_not be_nil
  end
end

describe Vintage::Live do
  it "announces a change on the review's topic and on its organization's inbox, without content" do
    person, review, revision, _thread = setup
    heard = [] of {String, String}
    topics = [Vintage::Live.review_topic(review.id.not_nil!), Vintage::Live.inbox_topic(review.organization_id)]
    subscriptions = topics.map { |topic| Azu::PubSub.subscribe(topic) { |message| heard << {message.topic, message.payload} } }

    Vintage::Threads::Open.new.call(review, revision, Fixtures.author(person), "A secret remark")
    subscriptions.each(&.cancel)

    heard.should eq [{topics[0], "thread"}, {topics[1], "thread"}]
  end
end
