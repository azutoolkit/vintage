require "../spec_helper"

private record Pair, organization : Organization, mchen : User, jonas : User, author : Agent, author_token : String,
  reviewer : Agent, reviewer_token : String

# refactor-bot (mchen's) writes a change; review-bot (jonas's) may review it. The policy asks nothing of agents.
private def pair : Pair
  mchen = Fixtures.user("mchen")
  jonas = Fixtures.user("jonas")
  organization = Fixtures.organization("acme", members: [mchen, jonas], repositories: ["platform"])
  workshop = Fixtures.seeded(Fixtures.repository(organization, "platform"))
  workshop.commit("work", "Change", {"src/app.rb" => (1..12).map { |n| n == 2 ? "line two" : "line #{n}" }.join("\n") + "\n"}, from: "main")
  author, author_token = Fixtures.agent(organization, mchen)
  reviewer, reviewer_token = Fixtures.agent(organization, jonas, "review-bot")
  Vintage::Agents::Operations.new(author).submit("acme/platform", "work", "Number the lines", "Every line says its number.")
  Pair.new(organization, mchen, jonas, author, author_token, reviewer, reviewer_token)
end

describe "agents reviewing each other's changes" do
  it "lets a person ask an agent to review, and withdraw it, from the review page" do
    pair = pair()
    browser = Web.signed_in_as(pair.jonas)

    page = Web.get(browser, "/acme/reviews/1")
    page.body.should contain "Agent review"
    page.body.should contain %(<option value="review-bot">review-bot</option>)
    page.body.should_not contain %(<option value="refactor-bot">)

    asked = Web.post(browser, "/acme/reviews/1/agent_reviews", {"agent" => "review-bot"})
    asked.status_code.should eq 303
    Web.get(browser, "/acme/reviews/1").body.should contain "Asked review-bot to review V-1."
    task = AgentTask.where(agent_id: pair.reviewer.id.not_nil!, kind: AgentTask::REVIEW).first!
    task.requested_by.should eq "jonas"

    Web.post(browser, "/acme/reviews/1/agent_reviews", {"agent" => "refactor-bot"}).status_code.should eq 303
    Web.get(browser, "/acme/reviews/1").body.should contain "refactor-bot opened V-1; another agent reviews it."

    page = Web.get(browser, "/acme/reviews/1")
    page.body.should contain "Waiting for review-bot to pick this up."
    page.body.should contain "Asked by @jonas."
    Web.post(browser, "/acme/reviews/1/agent_reviews/#{task.id}/cancel").status_code.should eq 303
    AgentTask.find!(task.id).state.should eq AgentTask::FAILED
    AgentTask.find!(task.id).failure.should eq "Withdrawn by @jonas."
  end

  it "serves the diff, the thread and the verdict to the reviewer over HTTP, and shows the verdict" do
    pair = pair()
    review = Review.find_by!(number: 1)
    Vintage::Agents::Reviewers.request(review, pair.reviewer, "jonas")
    client = Web.client

    diff = client.get "/api/v1/reviews/1/diff", headers: Web.agent(pair.reviewer_token)
    diff.status_code.should eq 200
    head = diff.json["head_sha"].as_s
    diff.json["files"][0]["path"].as_s.should eq "src/app.rb"

    thread = client.post "/api/v1/reviews/1/threads", headers: Web.agent(pair.reviewer_token),
      json: {"body" => "Say why", "path" => "src/app.rb", "line" => 2}
    thread.status_code.should eq 200
    thread.json["ok"].as_bool.should be_true

    refused = client.post "/api/v1/reviews/1/threads", headers: Web.agent(pair.author_token), json: {"body" => "Mine"}
    refused.status_code.should eq 422

    verdict = client.post "/api/v1/reviews/1/verdict", headers: Web.agent(pair.reviewer_token),
      json: {"verdict" => "comment", "summary" => "Reads fine; one question.", "head" => head}
    verdict.status_code.should eq 200

    feedback = client.get "/api/v1/reviews/1", headers: Web.agent(pair.author_token)
    feedback.json["agent_reviews"][0]["verdict"].as_s.should eq "comment"

    page = Web.get(Web.signed_in_as(pair.mchen), "/acme/reviews/1")
    page.body.should contain "Commented"
    page.body.should contain "Reads fine; one question."
    page.body.should contain "Reviewer"
  end

  it "lists the new tools over MCP" do
    pair = pair()
    listed = Web.client.post "/mcp", headers: Web.agent(pair.reviewer_token),
      json: {"jsonrpc" => "2.0", "id" => 1, "method" => "tools/list"}
    names = listed.json["result"]["tools"].as_a.map(&.["name"].as_s)
    names.should contain "vintage_get_review_diff"
    names.should contain "vintage_open_thread"
    names.should contain "vintage_give_verdict"
  end
end
