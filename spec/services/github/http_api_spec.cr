require "../../spec_helper"
require "http/server"
require "openssl_ext"

# A stand-in for api.github.com: answers the paths the client asks for and records what it was sent.
private class StubGitHub
  getter requests = [] of {String, String, String?}
  getter address : String

  def initialize(&@answer : String, String -> {Int32, String})
    @server = HTTP::Server.new do |context|
      request = context.request
      @requests << {request.method, request.resource, request.headers["Authorization"]?}
      status, body = @answer.call(request.method, request.resource)
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.print body
    end
    bound = @server.bind_tcp("127.0.0.1", 0)
    @address = "http://127.0.0.1:#{bound.port}"
    spawn { @server.listen }
    Fiber.yield
  end

  def close : Nil
    @server.close
  end
end

private def with_github(answer : String, String -> {Int32, String}, &)
  stub = StubGitHub.new(&answer)
  begin
    yield Vintage::GitHub::HttpApi.new(stub.address), stub
  ensure
    stub.close
  end
end

private def people(range : Range(Int32, Int32)) : String
  range.map { |i| {"id" => i, "login" => "user#{i}", "avatar_url" => nil} }.to_json
end

describe Vintage::GitHub::HttpApi do
  it "follows pages to the end and marks admins" do
    answer = ->(_method : String, resource : String) do
      case resource
      when .includes?("role=admin")                      then {200, people(1..2)}
      when .includes?("role=member&per_page=100&page=1") then {200, people(1..100)}
      when .includes?("role=member&per_page=100&page=2") then {200, people(101..130)}
      else                                                    {500, %({"message":"unexpected #{resource}"})}
      end
    end
    with_github(answer) do |api, stub|
      members = api.members("inst-token", "acme")
      members.size.should eq 130
      members.select(&.admin).map(&.login).should eq ["user1", "user2"]
      stub.requests.all? { |(_, _, auth)| auth == "Bearer inst-token" }.should be_true
      stub.requests.map(&.[1]).count(&.includes?("role=member")).should eq 2
    end
  end

  it "opens, reads and lists pull requests" do
    pull = {"number" => 7, "state" => "open", "merged" => false, "draft" => false, "title" => "Fix", "body" => nil,
            "html_url" => "https://github.com/acme/platform/pull/7", "user" => {"login" => "ana"},
            "head" => {"ref" => "fix", "sha" => "a" * 40, "repo" => {"full_name" => "acme/platform"}}, "base" => {"ref" => "main"}}
    answer = ->(method : String, resource : String) do
      case {method, resource}
      when {"POST", "/repos/acme/platform/pulls"}    then {201, pull.to_json}
      when {"GET", "/repos/acme/platform/pulls/7"}   then {200, pull.merge({"state" => "closed", "merged_at" => "2026-01-01T00:00:00Z"}).to_json}
      when {"PATCH", "/repos/acme/platform/pulls/7"} then {200, pull.merge({"title" => "Renamed"}).to_json}
      else
        resource.starts_with?("/repos/acme/platform/pulls?state=open") ? {200, [pull].to_json} : {500, %({"message":"unexpected #{method} #{resource}"})}
      end
    end
    with_github(answer) do |api, stub|
      created = api.create_pull("t", "acme/platform", "Fix", "fix", "main", "Because.")
      created.number.should eq 7
      created.body.should eq ""
      created.author.should eq "ana"
      created.head_repository.should eq "acme/platform"
      created.open?.should be_true
      api.pull("t", "acme/platform", 7).merged.should be_true
      api.update_pull("t", "acme/platform", 7, title: "Renamed").title.should eq "Renamed"
      api.open_pulls("t", "acme/platform").map(&.head_sha).should eq ["a" * 40]
      stub.requests.map(&.[0]).should eq ["POST", "GET", "PATCH", "GET"]
    end
  end

  it "reads what CI says about a commit from check runs and commit statuses, in Vintage's words" do
    sha = "b" * 40
    answer = ->(_method : String, resource : String) do
      if resource.starts_with?("/repos/acme/platform/commits/#{sha}/check-runs")
        {200, {"check_runs" => [
          {"id" => 41_i64, "name" => "unit", "status" => "completed", "conclusion" => "success", "started_at" => "2026-12-19T10:00:00Z", "completed_at" => "2026-12-19T10:05:00Z", "check_suite" => {"id" => 7_i64}},
          {"name" => "lint", "status" => "completed", "conclusion" => "timed_out"},
          {"name" => "e2e", "status" => "in_progress", "conclusion" => nil},
          {"name" => "docs", "status" => "completed", "conclusion" => "skipped"},
        ]}.to_json}
      elsif resource == "/repos/acme/platform/commits/#{sha}/status"
        {200, {"state" => "pending", "statuses" => [
          {"context" => "deploy/preview", "state" => "success", "description" => "Ready"},
          {"context" => "legacy-ci", "state" => "error", "description" => "Broke"},
        ]}.to_json}
      else
        {500, %({"message":"unexpected #{resource}"})}
      end
    end
    with_github(answer) do |api, _|
      checks = api.commit_checks("t", "acme/platform", sha)
      checks.map { |check| {check.name, check.state} }.should eq [
        {"unit", "passed"}, {"lint", "failed"}, {"e2e", "pending"}, {"docs", "passed"},
        {"deploy/preview", "passed"}, {"legacy-ci", "failed"},
      ]
      run = checks[0].run.not_nil!
      {run.id, run.suite_id, run.finished_at - run.started_at}.should eq({41_i64, 7_i64, 5.minutes})
      checks[1..].compact_map(&.run).should be_empty
      checks[1].summary.should eq "GitHub reported: timed_out"
      checks[5].summary.should eq "Broke"
    end
  end

  it "reads the checks a branch requires from its protection and its rulesets" do
    answer = ->(_method : String, path : String) do
      case path
      when .starts_with?("/repos/acme/platform/branches/release%2F1")
        {200, {name: "release/1", protection: {enabled: true, required_status_checks: {contexts: ["unit", "lint"]}}}.to_json}
      when .starts_with?("/repos/acme/platform/rules/branches/release%2F1")
        {200, [{type: "deletion"}, {type: "required_status_checks", parameters: {required_status_checks: [{context: "lint"}, {context: "e2e"}]}}].to_json}
      when .starts_with?("/repos/acme/free/branches/main") then {200, {name: "main", protection: {enabled: false}}.to_json}
      when .starts_with?("/repos/acme/free/rules")         then {403, {message: "Upgrade to use this"}.to_json}
      when .starts_with?("/repos/acme/empty")              then {404, {message: "Branch not found"}.to_json}
      else                                                      {500, {message: "Broken"}.to_json}
      end
    end
    with_github(answer) do |api, _|
      api.required_checks("t", "acme/platform", "release/1").should eq ["unit", "lint", "e2e"]
      api.required_checks("t", "acme/free", "main").should be_empty
      api.required_checks("t", "acme/empty", "main").should be_empty
      expect_raises(Vintage::GitHub::Error) { api.required_checks("t", "acme/broken", "main") }
    end
  end

  it "comments on a pull request and reports a commit status" do
    answer = ->(method : String, resource : String) do
      method == "POST" && resource.in?("/repos/acme/platform/issues/7/comments", "/repos/acme/platform/statuses/#{"c" * 40}") ? {201, "{}"} : {500, %({"message":"unexpected #{resource}"})}
    end
    with_github(answer) do |api, stub|
      api.comment("t", "acme/platform", 7, "Landed.")
      api.set_status("t", "acme/platform", "c" * 40, "success", "Approved in Vintage", "https://vintage.example.com/acme/reviews/1", "vintage/review")
      stub.requests.size.should eq 2
    end
  end

  it "lists the installation's repositories from the object answer" do
    answer = ->(_method : String, _resource : String) do
      {200, {"total_count" => 1, "repositories" => [{"id" => 7, "name" => "platform", "full_name" => "acme/platform",
                                                     "private" => true, "archived" => false, "default_branch" => "trunk"}]}.to_json}
    end
    with_github(answer) do |api, _|
      repository = api.repositories("t").first
      repository.full_name.should eq "acme/platform"
      repository.default_branch.should eq "trunk"
      repository.private.should be_true
    end
  end

  it "maps GitHub's permission names, and a 404 to none" do
    answer = ->(_method : String, resource : String) do
      case resource
      when .includes?("/collaborators/maintainer/") then {200, %({"permission":"write","user":{"role_name":"maintain"}})}
      when .includes?("/collaborators/triager/")    then {200, %({"permission":"read","user":{"role_name":"triage"}})}
      when .includes?("/collaborators/owner/")      then {200, %({"permission":"admin"})}
      else                                               {404, %({"message":"Not Found"})}
      end
    end
    with_github(answer) do |api, _|
      api.permission("t", "acme/platform", "maintainer").write?.should be_true
      api.permission("t", "acme/platform", "triager").should eq Vintage::GitHub::Permission::Read
      api.permission("t", "acme/platform", "owner").should eq Vintage::GitHub::Permission::Admin
      api.permission("t", "acme/platform", "stranger").should eq Vintage::GitHub::Permission::None
    end
  end

  it "speaks as the app with a signed token, and exchanges it for an installation token" do
    key = OpenSSL::PKey::RSA.new(2048)
    answer = ->(method : String, _resource : String) do
      if method == "POST"
        {201, %({"token":"ghs_example","expires_at":"2026-12-19T13:00:00Z"})}
      else
        {200, %({"id":99,"account":{"id":5,"login":"acme","type":"Organization"},"suspended_at":null})}
      end
    end
    with_github(answer) do |api, stub|
      app = Vintage::GitHub::AppIdentity.new("4242", key.to_pem)
      installation = api.installation(app, 99_i64)
      installation.account.organization?.should be_true
      installation.suspended.should be_false
      api.installation_token(app, 99_i64).expires_at.should eq Time.utc(2026, 12, 19, 13, 0, 0)

      bearer = stub.requests.first[2].to_s.lchop("Bearer ")
      payload, _ = JWT.decode(bearer, key.public_key.to_pem, JWT::Algorithm::RS256)
      payload["iss"].should eq "4242"
    end
  end

  it "raises with GitHub's status and message, never the token" do
    answer = ->(_method : String, _resource : String) { {403, %({"message":"Resource not accessible by integration"})} }
    with_github(answer) do |api, _|
      error = expect_raises(Vintage::GitHub::Error) { api.teams("ghs_secret_token", "acme") }
      error.http_status.should eq 403
      error.message.to_s.should contain "Resource not accessible by integration"
      error.message.to_s.should_not contain "ghs_secret_token"
    end
  end

  it "reports an unreachable GitHub as an error, not a crash" do
    api = Vintage::GitHub::HttpApi.new("http://127.0.0.1:1")
    expect_raises(Vintage::GitHub::Error, /could not be reached/) { api.teams("t", "acme") }
  end
end
