require "../spec_helper"

# The MCP side of the agent API: `Azu::MCP::Handler` at /mcp, serving the /api/v1 endpoints that declare `mcp_tool`.

# The tools agents knew before they moved onto the endpoints: the same names, taking the same arguments.
private TOOLS = {
  "vintage_list_repositories"   => [] of String,
  "vintage_submit_changeset"    => %w[repository head title intent why base claims review answers batch proof],
  "vintage_get_review_feedback" => %w[review],
  "vintage_wait_for_work"       => %w[wait_seconds],
  "vintage_report_progress"     => %w[task message failed],
  "vintage_reply_to_thread"     => %w[thread body finish_task],
  "vintage_request_land"        => %w[review],
  "vintage_get_review_diff"     => %w[review path],
  "vintage_get_conflicts"       => %w[review],
  "vintage_open_thread"         => %w[review body path line side],
  "vintage_give_verdict"        => %w[review verdict summary head task],
  "vintage_delete_comment"      => %w[comment],
  "vintage_search_code"         => %w[query repository path review regex match_case word],
}

private def setup : {Agent, String}
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  workshop = Fixtures.seeded(Fixtures.repository(organization, "platform"))
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  Fixtures.agent(organization, mchen)
end

private def post(token : String, body : String, version : String? = nil) : Azu::Testing::Response
  headers = {"Content-Type" => "application/json"}
  headers["MCP-Protocol-Version"] = version if version
  Web.client.post "/mcp", headers: Web.agent(token, headers), body: body
end

private def ask(token : String, method : String, params = nil, version : String? = nil) : {Int32, JSON::Any}
  message = {"jsonrpc" => JSON::Any.new("2.0"), "id" => JSON::Any.new(1_i64), "method" => JSON::Any.new(method)}
  message["params"] = JSON.parse(params.to_json) if params
  response = post(token, message.to_json, version)
  {response.status_code, response.body.empty? ? JSON::Any.new(nil) : JSON.parse(response.body)}
end

private def tool(token : String, name : String, arguments = {} of String => String) : JSON::Any
  status, answer = ask(token, "tools/call", {"name" => name, "arguments" => arguments})
  status.should eq 200
  answer["result"]
end

describe "MCP at /mcp" do
  it "agrees on a protocol version, says what it is and records the client" do
    agent, token = setup

    status, answer = ask(token, "initialize", {"protocolVersion" => "2025-06-18", "capabilities" => {} of String => String,
                                               "clientInfo" => {"name" => "claude-code", "version" => "2.1"}})
    status.should eq 200
    answer["id"].should eq 1
    result = answer["result"]
    result["protocolVersion"].should eq "2025-06-18"
    result["capabilities"]["tools"].should eq JSON.parse(%({"listChanged":false}))
    result["serverInfo"]["name"].should eq "vintage"
    result["serverInfo"]["version"].should eq Vintage::VERSION
    result["instructions"].as_s.should contain "vintage_wait_for_work"
    Agent.find!(agent.id.not_nil!).client.should eq "claude-code 2.1"

    # A version it does not know is answered with the latest it does.
    ask(token, "initialize", {"protocolVersion" => "2099-01-01"})[1]["result"]["protocolVersion"].should eq "2025-11-25"
    ask(token, "ping")[1]["result"].should eq JSON.parse("{}")
    ask(token, "ping", version: "1999-01-01")[0].should eq 400
  end

  it "answers a notification with nothing and refuses what is not one JSON-RPC message" do
    _agent, token = setup

    accepted = post(token, %({"jsonrpc":"2.0","method":"notifications/initialized"}))
    accepted.status_code.should eq 202
    accepted.body.should eq ""

    broken = post(token, "{not json")
    broken.status_code.should eq 400
    broken.json["error"]["code"].should eq -32700

    post(token, %([{"jsonrpc":"2.0","id":1,"method":"ping"}])).json["error"]["code"].should eq -32600
    ask(token, "resources/list")[1]["error"]["code"].should eq -32601
  end

  it "lists the twelve tools under the names and arguments agents already use" do
    _agent, token = setup
    tools = ask(token, "tools/list")[1]["result"]["tools"].as_a

    tools.map(&.["name"].as_s).sort.should eq TOOLS.keys.sort
    tools.each do |tool|
      name = tool["name"].as_s
      tool["title"].as_s.should_not be_empty
      tool["description"].as_s.size.should be > 40
      schema = tool["inputSchema"]
      schema["type"].should eq "object"
      schema["additionalProperties"].should eq false
      properties = schema["properties"]?.try(&.as_h) || {} of String => JSON::Any
      properties.keys.sort.should eq TOOLS[name].sort
      properties.each_value { |property| property["description"]?.try(&.as_s).should_not be_nil }
      (schema["required"]?.try(&.as_a.map(&.as_s)) || [] of String).each { |required| properties.has_key?(required).should be_true }
      tool["annotations"]["openWorldHint"].should eq false
      # Left out, a client takes a tool that writes for a destructive one and asks before every call.
      # Deleting a comment erases its text: that one says so.
      destructive = name == "vintage_delete_comment"
      tool["annotations"]["destructiveHint"].should eq destructive unless tool["annotations"]["readOnlyHint"] == true
    end
    by_name = tools.to_h { |tool| {tool["name"].as_s, tool} }
    by_name["vintage_get_review_feedback"]["annotations"]["readOnlyHint"].should eq true
    by_name["vintage_request_land"]["annotations"]["idempotentHint"].should eq true
    by_name["vintage_request_land"]["inputSchema"]["required"].should eq JSON.parse(%(["review"]))
    by_name["vintage_report_progress"]["inputSchema"]["required"].as_a.should contain "task"
  end

  it "runs a tool and answers with the same thing as text and as structure" do
    _agent, token = setup

    listed = tool(token, "vintage_list_repositories")
    listed["isError"].should eq false
    listed["structuredContent"]["repositories"][0]["name"].should eq "acme/platform"
    JSON.parse(listed["content"][0]["text"].as_s).should eq listed["structuredContent"]

    submitted = tool(token, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "Change the app",
                                                         "claims" => [{"text" => "The app is changed", "path" => "src/app.rb", "line" => 1}]})
    submitted["isError"].should eq false
    submitted["structuredContent"]["review"].should eq "V-1"
    Claim.count.should eq 1

    # A proof is an object with a kind and tests; a key it does not know is refused before anything is opened.
    bad = tool(token, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T",
                                                   "proof" => {"kind" => "fix", "tests" => ["spec/app_spec.rb"], "why" => "x"}})
    bad["isError"].should eq true
    bad["content"][0]["text"].as_s.should contain "why"
    wrong = tool(token, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T",
                                                     "proof" => {"kind" => "fix", "tests" => ["src/app.rb"]}})
    wrong["isError"].should eq true
    Review.count.should eq 1
    proved = tool(token, "vintage_submit_changeset", {"head" => "work", "review" => 1, "proof" => {"kind" => "refactor"}})
    proved["content"][0]["text"].as_s.should contain "will prove the refactor"
    tool(token, "vintage_get_review_feedback", {"review" => 1})["structuredContent"]["proof"]["kind"].should eq "refactor"

    # A review is named by its number or its label.
    tool(token, "vintage_get_review_feedback", {"review" => "V-1"})["structuredContent"]["title"].should eq "Change the app"
    tool(token, "vintage_get_review_feedback", {"review" => 1})["structuredContent"]["number"].should eq 1
    tool(token, "vintage_wait_for_work", {"wait_seconds" => 0})["structuredContent"]["task"].raw.should be_nil
  end

  it "tells the model what was wrong with a call, and keeps protocol errors for the client" do
    _agent, token = setup

    refused = tool(token, "vintage_request_land", {"review" => 9})
    refused["isError"].should eq true
    JSON.parse(refused["content"][0]["text"].as_s)["error"]["message"].should eq "There is no review V-9 for you"
    refused["structuredContent"]?.should be_nil

    tool(token, "vintage_get_review_feedback", {"review" => 1, "verbose" => true})["content"][0]["text"].as_s.should contain "Unknown argument: verbose"
    tool(token, "vintage_get_review_feedback")["isError"].should eq true
    tool(token, "vintage_report_progress", {"task" => "one", "message" => "x"})["isError"].should eq true
    tool(token, "vintage_wait_for_work", {"wait_seconds" => 99})["isError"].should eq true
    tool(token, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T", "claims" => [{"line" => 3}]})["isError"].should eq true
    Review.count.should eq 0

    ask(token, "tools/call", {"name" => "vintage_approve", "arguments" => {} of String => String})[1]["error"]["code"].should eq -32602
    ask(token, "tools/call", {"arguments" => {} of String => String})[1]["error"]["code"].should eq -32602
    ask(token, "tools/call", {"name" => "vintage_list_repositories", "arguments" => [1]})[1]["error"]["code"].should eq -32602
  end
end
