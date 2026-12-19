require "../../spec_helper"

private def server : {Vintage::Mcp::Server, Agent, Organization}
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  workshop = Fixtures.seeded(Fixtures.repository(organization, "platform"))
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  agent, _token = Fixtures.agent(organization, mchen)
  {Vintage::Mcp::Server.new(agent), agent, organization}
end

private def ask(server : Vintage::Mcp::Server, method : String, params = nil, id = 1, version : String? = nil) : {Int32, JSON::Any}
  message = {"jsonrpc" => JSON::Any.new("2.0"), "id" => JSON::Any.new(id.to_i64), "method" => JSON::Any.new(method)}
  message["params"] = JSON.parse(params.to_json) if params
  reply = server.handle(message.to_json, version)
  {reply.status, JSON.parse(reply.body)}
end

private def tool(server : Vintage::Mcp::Server, name : String, arguments = {} of String => String) : JSON::Any
  status, answer = ask(server, "tools/call", {"name" => name, "arguments" => arguments})
  status.should eq 200
  answer["result"]
end

describe Vintage::Mcp::Server do
  it "agrees on a protocol version and says what it is" do
    server, agent, _organization = server()

    status, answer = ask(server, "initialize", {"protocolVersion" => "2025-06-18", "capabilities" => {} of String => String,
                                                "clientInfo" => {"name" => "claude-code", "version" => "2.1"}})
    status.should eq 200
    answer["jsonrpc"].should eq "2.0"
    answer["id"].should eq 1
    result = answer["result"]
    result["protocolVersion"].should eq "2025-06-18"
    result["capabilities"].should eq JSON.parse(%({"tools":{"listChanged":false}}))
    result["serverInfo"]["name"].should eq "vintage"
    result["instructions"].as_s.should contain "vintage_wait_for_work"
    Agent.find!(agent.id.not_nil!).client.should eq "claude-code 2.1"

    # A version it does not know is answered with the latest it does.
    _status, newer = ask(server, "initialize", {"protocolVersion" => "2099-01-01"})
    newer["result"]["protocolVersion"].should eq Vintage::Mcp::LATEST

    ask(server, "ping")[1]["result"].should eq JSON.parse("{}")
    ask(server, "ping", version: "2025-11-25")[0].should eq 200
    ask(server, "ping", version: "1999-01-01")[0].should eq 400
  end

  it "answers a notification with nothing and refuses what is not one JSON-RPC message" do
    server, _agent, _organization = server()

    accepted = server.handle(%({"jsonrpc":"2.0","method":"notifications/initialized"}), nil)
    accepted.status.should eq 202
    accepted.body.should eq ""
    server.handle(%({"jsonrpc":"2.0","id":7,"result":{}}), nil).status.should eq 202

    broken = server.handle("{not json", nil)
    broken.status.should eq 400
    JSON.parse(broken.body)["error"]["code"].should eq -32700

    [%([{"jsonrpc":"2.0","id":1,"method":"ping"}]), %("ping"), %({"id":1,"method":"ping"}), %({"jsonrpc":"2.0","id":{},"method":"ping"})].each do |body|
      reply = server.handle(body, nil)
      reply.status.should eq 400
      JSON.parse(reply.body)["error"]["code"].should eq -32600
    end

    status, unknown = ask(server, "resources/list")
    status.should eq 200
    unknown["error"]["code"].should eq -32601
  end

  it "lists the seven tools with a schema that takes nothing else" do
    server, _agent, _organization = server()
    tools = ask(server, "tools/list")[1]["result"]["tools"].as_a

    tools.map(&.["name"].as_s).should eq %w[vintage_list_repositories vintage_submit_changeset vintage_get_review_feedback
      vintage_wait_for_work vintage_report_progress vintage_reply_to_thread vintage_request_land]
    tools.each do |tool|
      tool["description"].as_s.size.should be > 40
      tool["title"].as_s.should_not be_empty
      schema = tool["inputSchema"]
      schema["type"].should eq "object"
      schema["additionalProperties"].should eq false
      # Every required argument is one the schema describes.
      (schema["required"]?.try(&.as_a.map(&.as_s)) || [] of String).each { |name| schema["properties"][name]?.should_not be_nil }
    end
  end

  it "runs a tool and answers with the same thing as text and as structure" do
    server, _agent, _organization = server()

    listed = tool(server, "vintage_list_repositories")
    listed["isError"].should eq false
    listed["structuredContent"]["repositories"][0]["name"].should eq "acme/platform"
    JSON.parse(listed["content"][0]["text"].as_s).should eq listed["structuredContent"]

    submitted = tool(server, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "Change the app",
                                                          "claims" => [{"text" => "The app is changed", "path" => "src/app.rb", "line" => 1}]})
    submitted["structuredContent"]["review"].should eq "V-1"
    Claim.count.should eq 1

    # A proof is an object with a kind and tests; a key it does not know is refused before anything is opened.
    bad = tool(server, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T",
                                                    "proof" => {"kind" => "fix", "tests" => ["spec/app_spec.rb"], "why" => "x"}})
    bad["isError"].should eq true
    bad["content"][0]["text"].as_s.should contain "why"
    wrong = tool(server, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T",
                                                      "proof" => {"kind" => "fix", "tests" => ["src/app.rb"]}})
    wrong["isError"].should eq true
    Review.count.should eq 1
    proved = tool(server, "vintage_submit_changeset", {"head" => "work", "review" => 1, "proof" => {"kind" => "refactor"}})
    proved["content"][0]["text"].as_s.should contain "will prove the refactor"
    tool(server, "vintage_get_review_feedback", {"review" => 1})["structuredContent"]["proof"]["kind"].should eq "refactor"

    # A review is named by its number or its label.
    tool(server, "vintage_get_review_feedback", {"review" => "V-1"})["structuredContent"]["title"].should eq "Change the app"
    tool(server, "vintage_get_review_feedback", {"review" => 1})["structuredContent"]["number"].should eq 1
    tool(server, "vintage_wait_for_work", {"wait_seconds" => 0})["structuredContent"]["task"].raw.should be_nil
  end

  it "tells the model what was wrong with a call, and keeps protocol errors for the client" do
    server, _agent, _organization = server()

    refused = tool(server, "vintage_request_land", {"review" => 9})
    refused["isError"].should eq true
    refused["content"][0]["text"].should eq "There is no review V-9 for you"
    refused["structuredContent"]?.should be_nil

    tool(server, "vintage_get_review_feedback", {"review" => 1, "verbose" => true})["content"][0]["text"].as_s.should contain "Unknown argument: verbose"
    tool(server, "vintage_get_review_feedback")["isError"].should eq true
    tool(server, "vintage_report_progress", {"task" => "one", "message" => "x"})["isError"].should eq true
    tool(server, "vintage_submit_changeset", {"repository" => "acme/platform", "head" => "work", "title" => "T", "claims" => [{"line" => 3}]})["isError"].should eq true
    Review.count.should eq 0

    _status, unknown = ask(server, "tools/call", {"name" => "vintage_approve", "arguments" => {} of String => String})
    unknown["error"]["code"].should eq -32602
    _status, nameless = ask(server, "tools/call", {"arguments" => {} of String => String})
    nameless["error"]["code"].should eq -32602
    _status, listed = ask(server, "tools/call", {"name" => "vintage_list_repositories", "arguments" => [1]})
    listed["error"]["code"].should eq -32602
  end
end
