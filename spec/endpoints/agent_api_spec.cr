require "../spec_helper"

private record Setup, organization : Organization, mchen : User, agent : Agent, token : String, workshop : Vintage::Hosts::Workshop

private def setup : Setup
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  workshop = Fixtures.seeded(Fixtures.repository(organization, "platform"))
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  agent, token = Fixtures.agent(organization, mchen)
  Setup.new(organization, mchen, agent, token, workshop)
end

private def error(response : Azu::Testing::Response) : String
  response.content_type.to_s.should start_with "application/json"
  response.json["error"]["message"].as_s.should_not be_empty
  response.json["error"]["code"].as_s
end

private def rpc(token : String, body, extra = {} of String => String) : Azu::Testing::Response
  Web.client.post "/mcp", headers: Web.agent(token, extra), json: body
end

describe "what an agent calls" do
  it "lets nobody in without the token of an active agent" do
    setup = setup()
    client = Web.client

    ["/api/v1/repositories", "/api/v1/reviews/1", "/api/v1/nothing-here"].each do |path|
      refused = client.get path, headers: Web.agent(nil)
      refused.status_code.should eq 401
      refused.header("WWW-Authenticate").should eq %(Bearer realm="vintage")
      error(refused).should eq "unauthorized"
    end
    client.post("/mcp", headers: Web.agent(nil), json: {"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}).status_code.should eq 401
    client.get("/api/v1/repositories", headers: Web.agent(Vintage::Agents::Token.generate)).status_code.should eq 401
    client.get("/api/v1/repositories", headers: Web.agent("vtg_")).status_code.should eq 401
    client.get("/api/v1/repositories", headers: {"Authorization" => "Basic #{setup.token}"}).status_code.should eq 401
    client.get("/api/v1/repositories", headers: Web.agent(setup.agent.token_digest)).status_code.should eq 401
    client.get("/api/v1/repositories", headers: Web.agent(setup.token)).status_code.should eq 200

    Vintage::Agents::Registry.revoke(setup.agent, "@owner")
    client.get("/api/v1/repositories", headers: Web.agent(setup.token)).status_code.should eq 401
    Web.client.post("/mcp", headers: Web.agent(setup.token), json: {"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}).status_code.should eq 401
  end

  it "does not take a signed-in person for an agent, or a call from another site's page" do
    setup = setup()
    browser = Web.signed_in_as(setup.mchen)
    browser.get("/api/v1/repositories", headers: Web.agent(nil)).status_code.should eq 401
    browser.post("/mcp", headers: Web.agent(nil), json: {"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}).status_code.should eq 401

    foreign = Web.client.get "/api/v1/repositories", headers: Web.agent(setup.token, {"Origin" => "https://evil.example"})
    foreign.status_code.should eq 403
    error(foreign).should eq "forbidden_origin"
    rpc(setup.token, {"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}, {"Origin" => "null"}).status_code.should eq 403
    own = URI.parse(Vintage::Address.base)
    Web.client.get("/api/v1/repositories", headers: Web.agent(setup.token, {"Origin" => "#{own.scheme}://#{own.host}"})).status_code.should eq 200
  end

  it "slows down an address that keeps guessing, and an agent that calls too often" do
    setup = setup()
    client = Web.client
    statuses = (1..22).map { client.get("/api/v1/repositories", headers: Web.agent(Vintage::Agents::Token.generate)).status_code }
    statuses.first(20).uniq.should eq [401]
    statuses.last.should eq 429
    blocked = client.get "/api/v1/repositories", headers: Web.agent("vtg_wrong")
    blocked.header("Retry-After").to_s.to_i.should be > 0
    error(blocked).should eq "too_many_requests"
    # The right token still gets in from that address.
    client.get("/api/v1/repositories", headers: Web.agent(setup.token)).status_code.should eq 200

    Vintage::Agents::RateLimit.reset
    limit = Vintage::Agents::RateLimit::CALLS.threshold
    calls = (1..limit + 1).map { client.get("/api/v1/repositories", headers: Web.agent(setup.token)).status_code }
    calls.first(limit).uniq.should eq [200]
    calls.last.should eq 429
  end

  it "carries a change through the REST API" do
    setup = setup()
    client = Web.client
    headers = Web.agent(setup.token)

    listed = client.get "/api/v1/repositories", headers: headers
    listed.content_type.to_s.should start_with "application/json"
    listed.json["repositories"][0]["name"].should eq "acme/platform"

    opened = client.post "/api/v1/changesets", headers: headers, json: {
      "repository" => "acme/platform", "head" => "work", "title" => "Change the app", "intent" => "The app is changed.",
      "claims" => [{"text" => "The app is changed", "path" => "src/app.rb", "line" => 1}],
    }
    opened.status_code.should eq 201
    opened.json["review"].should eq "V-1"
    Review.first!.agent_id.should eq setup.agent.id
    Claim.count.should eq 1

    thread = Vintage::Threads::Open.new.call(Review.first!, Revision.first!, Fixtures.author(setup.mchen), "Undo this", instruct: true)
    work = client.post "/api/v1/work", headers: headers, json: {"wait" => 0}
    work.status_code.should eq 200
    task = work.json["task"]["id"].as_i64
    work.json["task"]["instruction"].should eq "Undo this"

    client.post("/api/v1/tasks/#{task}/progress", headers: headers, json: {"message" => "On it"}).json["ok"].should eq true
    AgentTask.find!(task).progress.should eq "On it"

    setup.workshop.commit("work", "Undo", {"src/app.rb" => "changed back\n"})
    revised = client.post "/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1, "answers" => [task]}
    revised.status_code.should eq 201
    revised.json["revision"].should eq 2

    AgentTask.find!(task).state.should eq AgentTask::DONE

    client.post("/api/v1/threads/#{thread.id}/replies", headers: headers, json: {"body" => "Undone in v2."}).status_code.should eq 200
    feedback = client.get "/api/v1/reviews/1", headers: headers
    feedback.json["revision"]["number"].should eq 2
    feedback.json["threads"][0]["comments"].as_a.last["body"].should eq "Undone in v2."
    client.get("/api/v1/reviews/V-1", headers: headers).json["number"].should eq 1

    land = client.post "/api/v1/reviews/1/land", headers: headers
    land.status_code.should eq 422
    error(land).should eq "refused"
    land.json["error"]["message"].as_s.should contain "Landing through Vintage is off"

    # `proof`: missing keeps the declaration, an object sets it, null removes it; a bad one is a 422.
    refused = client.post "/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1, "proof" => {"kind" => "guess"}}
    refused.status_code.should eq 422
    client.post("/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1, "proof" => {"kind" => "refactor"}})
      .json["message"].as_s.should contain "will prove the refactor"
    client.get("/api/v1/reviews/1", headers: headers).json["proof"]["kind"].should eq "refactor"
    client.post("/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1})
      .json["message"].as_s.should contain "will prove the refactor"
    client.post("/api/v1/changesets", headers: headers, json: {"head" => "work", "review" => 1, "proof" => nil}).status_code.should eq 201
    client.get("/api/v1/reviews/1", headers: headers).json["proof"]?.should be_nil
  end

  it "answers every mistake in one shape" do
    setup = setup()
    client = Web.client
    headers = Web.agent(setup.token)

    unknown = client.get "/api/v1/reviews/9", headers: headers
    unknown.status_code.should eq 404
    error(unknown).should eq "not_found"

    nowhere = client.get "/api/v1/no/such/thing", headers: headers
    nowhere.status_code.should eq 404
    error(nowhere).should eq "not_found"

    garbled = client.post "/api/v1/changesets", headers: headers.merge({"Content-Type" => "application/json"}), body: "{not json"
    garbled.status_code.should eq 400
    error(garbled).should eq "bad_request"
    garbled.body.should_not contain "backtrace"

    mistyped = client.post "/api/v1/changesets", headers: headers, json: {"repository" => 5}
    mistyped.status_code.should eq 400
    mistyped.json["error"]["message"].as_s.should contain "repository"

    too_long = client.post "/api/v1/work", headers: headers, json: {"wait" => 99}
    too_long.status_code.should eq 422
    too_long.json["error"]["message"].as_s.should contain "wait"

    refused = client.post "/api/v1/changesets", headers: headers, json: {"repository" => "acme/platform", "head" => "work"}
    refused.status_code.should eq 422
    error(refused).should eq "refused"
    Review.count.should eq 0
  end

  it "hides one organization's reviews from another's agent" do
    setup = setup()
    Vintage::Agents::Operations.new(setup.agent).submit("acme/platform", "work", "Change the app")
    thread = Vintage::Threads::Open.new.call(Review.first!, Revision.first!, Fixtures.author(setup.mchen), "Undo this", instruct: true)
    ana = Fixtures.user("ana")
    globex = Fixtures.organization("globex", members: [ana])
    _outsider, token = Fixtures.agent(globex, ana, "refactor-bot")
    client = Web.client
    headers = Web.agent(token)

    client.get("/api/v1/reviews/1", headers: headers).status_code.should eq 404
    client.post("/api/v1/reviews/1/land", headers: headers).status_code.should eq 404
    client.post("/api/v1/threads/#{thread.id}/replies", headers: headers, json: {"body" => "Hello"}).status_code.should eq 404
    client.post("/api/v1/tasks/#{AgentTask.first!.id}/progress", headers: headers, json: {"message" => "Mine"}).status_code.should eq 404
    client.post("/api/v1/changesets", headers: headers, json: {"repository" => "acme/platform", "head" => "work", "title" => "Mine"}).status_code.should eq 404
    client.post("/api/v1/work", headers: headers, json: {"wait" => 0}).json["task"].raw.should be_nil
    client.get("/api/v1/repositories", headers: headers).json["repositories"].as_a.should be_empty

    called = rpc(token, {"jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
                         "params" => {"name" => "vintage_get_review_feedback", "arguments" => {"review" => 1}}})
    called.json["result"]["isError"].should eq true
    called.body.should_not contain "Change the app"
    Comment.count.should eq 1
    Review.count.should eq 1
  end

  it "speaks MCP over HTTP: one JSON answer per request, nothing for a notification" do
    setup = setup()

    started = rpc(setup.token, {"jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
                                "params" => {"protocolVersion" => "2025-11-25", "capabilities" => {} of String => String,
                                             "clientInfo" => {"name" => "spec-client", "version" => "1"}}})
    started.status_code.should eq 200
    started.content_type.to_s.should start_with "application/json"
    started.json["result"]["protocolVersion"].should eq "2025-11-25"
    started.header("Mcp-Session-Id").should be_nil
    stored = Agent.find!(setup.agent.id.not_nil!)
    stored.client.should eq "spec-client 1"
    stored.last_seen_at.should_not be_nil

    noted = rpc(setup.token, {"jsonrpc" => "2.0", "method" => "notifications/initialized"})
    noted.status_code.should eq 202
    noted.body.should eq ""

    tools = rpc(setup.token, {"jsonrpc" => "2.0", "id" => 2, "method" => "tools/list"}, {"MCP-Protocol-Version" => "2025-11-25"})
    tools.json["result"]["tools"].as_a.size.should eq 13

    rpc(setup.token, {"jsonrpc" => "2.0", "id" => 3, "method" => "ping"}, {"MCP-Protocol-Version" => "1999-01-01"}).status_code.should eq 400

    listening = Web.client.get "/mcp", headers: Web.agent(setup.token, {"Accept" => "text/event-stream"})
    listening.status_code.should eq 405
    listening.header("Allow").should eq "POST"

    huge = Web.client.post "/mcp", headers: Web.agent(setup.token, {"Content-Type" => "application/json"}), body: "x" * (1_048_577)
    huge.status_code.should eq 413
  end

  it "describes the REST API, and only that, to anyone" do
    setup()
    document = Web.client.get "/api/v1/openapi.json"
    document.status_code.should eq 200
    document.content_type.to_s.should start_with "application/json"
    json = document.json

    json["openapi"].as_s.should start_with "3.1"
    paths = json["paths"].as_h
    paths.keys.sort!.should eq %w[/api/v1/changesets /api/v1/comments/{id}/delete /api/v1/repositories /api/v1/reviews/{number} /api/v1/reviews/{number}/conflicts /api/v1/reviews/{number}/diff /api/v1/reviews/{number}/land /api/v1/reviews/{number}/threads /api/v1/reviews/{number}/verdict /api/v1/search /api/v1/tasks/{id}/progress /api/v1/threads/{id}/replies /api/v1/work]
    json["components"]["securitySchemes"]["agentToken"]["scheme"].should eq "bearer"
    json["security"].should eq JSON.parse(%([{"agentToken":[]}]))
    paths.each_value do |item|
      item.as_h.each_value do |operation|
        operation["summary"].as_s.should_not be_empty
        operation["responses"]["401"]["content"]["application/json"]["schema"]["$ref"].should eq "#/components/schemas/Error"
      end
    end
    # Every schema an operation points at is in the document, and nothing of the rest of the app is.
    document.body.scan(/"#\/components\/schemas\/([^"]+)"/).map(&.[1]).uniq.each { |name| json["components"]["schemas"][name]?.should_not be_nil }
    json["components"]["schemas"].as_h.keys.each { |name| (name == "Error" || name.starts_with?("Vintage.Agents.") || name.starts_with?("Vintage.Api.")).should be_true }
    document.body.should_not contain "/settings"
    document.body.should_not contain "Azu."
  end
end
