require "../spec_helper"
require "file_utils"
require "../../src/cli/runner"

# Hands the CLI's requests to the app in this process, as the agent whose token it was given.
private class InProcess < Vintage::Cli::Transport
  getter calls = [] of String
  getter bodies = [] of String?

  def initialize(@token : String)
  end

  def call(method : String, path : String, body : String?, patience : Time::Span) : Vintage::Cli::Answer
    @calls << "#{method} #{path}"
    @bodies << body
    headers = Web.agent(@token)
    headers["Content-Type"] = "application/json" if body
    response = Web.client.request(method, "/api/v1#{path}", headers: headers, body: body)
    Vintage::Cli::Answer.new(response.status_code, response.body, response.header("Retry-After"))
  end
end

private record Ran, code : Int32, stdout : String, err : String, transport : InProcess

private record Scene, mchen : User, agent : Agent, token : String, workshop : Vintage::Hosts::Workshop, dir : String

private def scene : Scene
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  workshop = Fixtures.seeded(Fixtures.repository(organization, "platform"))
  workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
  agent, token = Fixtures.agent(organization, mchen)
  dir = File.tempname("vintage-cli")
  Dir.mkdir(dir)
  [["init", "--quiet", "--initial-branch=work"], ["remote", "add", "origin", "git@github.com:acme/platform.git"]].each do |args|
    Process.run("git", ["-C", dir] + args).success?.should be_true
  end
  Scene.new(mchen, agent, token, workshop, dir)
end

private def vintage(scene : Scene, args : Array(String), stdin : String = "", env : Hash(String, String)? = nil) : Ran
  output = IO::Memory.new
  err = IO::Memory.new
  transport = InProcess.new(scene.token)
  env ||= {"VINTAGE_URL" => "https://vintage.example.com", "VINTAGE_TOKEN" => scene.token}
  code = Vintage::Cli.run(args, env, output, err, IO::Memory.new(stdin), transport, scene.dir)
  Ran.new(code, output.to_s, err.to_s, transport)
end

describe Vintage::Cli do
  it "walks a review from a Git directory: submit, work, progress, a revision, reply, review, land" do
    scene = scene()
    begin
      vintage(scene, %w[repos]).stdout.should eq "acme/platform  main  landing off\n"
      listed = vintage(scene, %w[repos --json])
      JSON.parse(listed.stdout)["repositories"][0]["name"].should eq "acme/platform"

      File.write(File.join(scene.dir, "notes.md"), "The app is changed.")
      opened = vintage(scene, ["submit", "--title", "Change the app", "--intent", "@#{File.join(scene.dir, "notes.md")}", "--why", "-",
                               "--claim", "The app is changed@src/app.rb:1", "--claim", "Nothing else moves"], stdin: "A user asked.")
      opened.err.should eq ""
      opened.code.should eq 0
      opened.stdout.should contain "/acme/reviews/1"
      sent = JSON.parse(opened.transport.bodies.first.not_nil!)
      sent["repository"].should eq "acme/platform"
      sent["head"].should eq "work"
      review = Review.first!
      review.intent.should eq "The app is changed."
      review.why.should eq "A user asked."
      Claim.order(position: :asc).all.map { |claim| {claim.body, claim.path, claim.line} }.should eq [{"The app is changed", "src/app.rb", 1}, {"Nothing else moves", nil, nil}]

      thread = Vintage::Threads::Open.new.call(review, Revision.first!, Fixtures.author(scene.mchen), "Undo this", instruct: true)
      work = vintage(scene, %w[work --wait 0])
      work.stdout.should contain "Undo this"
      task = AgentTask.first!.id.not_nil!
      work.stdout.should contain "Task #{task} (instruction) on V-1 Change the app"

      vintage(scene, ["progress", task.to_s, "On it"]).code.should eq 0
      AgentTask.find!(task).progress.should eq "On it"

      scene.workshop.commit("work", "Undo", {"src/app.rb" => "changed back\n"})
      revised = vintage(scene, ["submit", "--review", "V-1", "--head", "work", "--answers", task.to_s, "--json"])
      JSON.parse(revised.stdout)["revision"].should eq 2
      JSON.parse(revised.transport.bodies.first.not_nil!).as_h.keys.sort!.should eq %w[answers head review]

      vintage(scene, ["reply", thread.id.to_s, "-"], stdin: "@mchen undone in v2.").code.should eq 0
      shown = vintage(scene, %w[review 1])
      shown.stdout.should start_with "V-1 Change the app\n"
      shown.stdout.should contain "@mchen undone in v2."
      shown.stdout.should contain "Revision 2:"

      land = vintage(scene, %w[land 1])
      land.code.should eq 1
      land.stdout.should eq ""
      land.err.should contain "Landing through Vintage is off"
      refused = vintage(scene, %w[land 1 --json])
      refused.code.should eq 1
      JSON.parse(refused.stdout)["error"]["code"].should eq "refused"
    ensure
      FileUtils.rm_rf(scene.dir)
    end
  end

  it "sends each command to its route with the fields the API names" do
    scene = scene()
    begin
      {
        %w[diff 4 --path src/app.rb]                                                              => {"GET /reviews/4/diff?path=src%2Fapp.rb", nil},
        %w[conflicts V-4]                                                                         => {"GET /reviews/4/conflicts", nil},
        %w[search delay_for --repo acme/platform --path **/*.rb --review 3 --regex --case --word] => {"GET /search?query=delay_for&repository=acme%2Fplatform&path=%2A%2A%2F%2A.rb&review=3&regex=true&match_case=true&word=true", nil},
        %w[comment 4 Rename --path src/app.rb --line 3 --side old]                                => {"POST /reviews/4/threads", %({"body":"Rename","path":"src/app.rb","line":3,"side":"old"})},
        %w[delete-comment 9]                                                                      => {"POST /comments/9/delete", nil},
        %w[verdict 4 approve --summary Fine --head abcdef1 --task 2]                              => {"POST /reviews/4/verdict", %({"verdict":"approve","summary":"Fine","head":"abcdef1","task":2})},
        %w[reply 7 Done --done]                                                                   => {"POST /threads/7/replies", %({"body":"Done","finish_task":true})},
        %w[progress 5 Stuck --failed]                                                             => {"POST /tasks/5/progress", %({"message":"Stuck","failed":true})},
        %w[work]                                                                                  => {"POST /work", %({"wait":20})},
        %w[submit --review 2 --no-proof]                                                          => {"POST /changesets", %({"review":2,"proof":null})},
        %w[submit --review 2 --proof fix --test spec/a_spec.rb --batch 6]                         => {"POST /changesets", %({"review":2,"batch":6,"proof":{"kind":"fix","tests":["spec/a_spec.rb"]}})},
      }.each do |args, (call, body)|
        Vintage::Agents::RateLimit.store.reset
        ran = vintage(scene, args)
        ran.transport.calls.should eq [call]
        ran.transport.bodies.should eq [body]
        ran.code.should eq(args == %w[work] ? 0 : 1) # nothing here exists: the API says so, and the CLI passes it on
        ran.err.should_not eq("") unless args == %w[work]
      end
      found = vintage(scene, %w[search changed --review 1])
      found.code.should eq 1 # there is no review 1 in this scene
      vintage(scene, %w[search line]).stdout.should contain "acme/platform:src/app.rb:1:line 1\n"
    ensure
      FileUtils.rm_rf(scene.dir)
    end
  end

  it "sends nothing when the call is wrong, and exits 2" do
    scene = scene()
    begin
      ok = {"VINTAGE_URL" => "https://vintage.example.com", "VINTAGE_TOKEN" => scene.token}
      {
        { %w[repos], {"VINTAGE_URL" => "https://vintage.example.com"} } => "VINTAGE_TOKEN",
        { %w[repos], {"VINTAGE_TOKEN" => scene.token} } => "VINTAGE_URL",
        { %w[repos], {"VINTAGE_URL" => "http://vintage.example.com", "VINTAGE_TOKEN" => scene.token} } => "plain HTTP",
        { %w[repos --url ftp://x], ok } => "not an address",
        { %w[repos --sideways], ok } => "no option --sideways",
        { %w[review], ok } => "takes NUMBER",
        { %w[review twelve], ok } => "not a number",
        { %w[frobnicate], ok } => "unknown command",
        { %w[verdict 1 approve --summary Fine], ok } => "--head",
        { %w[work --wait 99], ok } => "0 to 50",
        { %w[submit --intent x], ok } => "--title",
        { %w[submit --review 1 --intent @/nowhere/at/all], ok } => "could not be read",
        { %w[submit --review 1 --test a], ok } => "--proof fix",
        { %w[comment 1 Body --line 3], ok } => "--path",
      }.each do |(args, env), says|
        ran = vintage(scene, args, env: env)
        ran.err.should contain says
        ran.code.should eq 2
        ran.transport.calls.should be_empty
        ran.stdout.should eq ""
      end
      local = vintage(scene, %w[repos], env: {"VINTAGE_URL" => "http://localhost:4000", "VINTAGE_TOKEN" => scene.token})
      local.code.should eq 0
      vintage(scene, %w[repos --insecure-http], env: {"VINTAGE_URL" => "http://vintage.internal", "VINTAGE_TOKEN" => scene.token}).code.should eq 0
    ensure
      FileUtils.rm_rf(scene.dir)
    end
  end

  it "never prints the token, and says what a wrong one or too many calls mean" do
    scene = scene()
    begin
      everything = [%w[help], %w[submit --help], %w[repos], %w[repos --json], %w[review 99], %w[frobnicate]].map do |args|
        ran = vintage(scene, args)
        ran.stdout + ran.err
      end
      everything.join.should_not contain scene.token
      vintage(scene, %w[help submit]).stdout.should contain "--push"
      vintage(scene, %w[version]).stdout.should eq "#{Vintage::VERSION}\n"

      Vintage::Agents::Registry.revoke(scene.agent, "@owner")
      revoked = vintage(scene, %w[repos])
      revoked.code.should eq 1
      revoked.err.should eq "vintage: the server did not accept the token in VINTAGE_TOKEN.\n"
    ensure
      FileUtils.rm_rf(scene.dir)
    end
  end
end
