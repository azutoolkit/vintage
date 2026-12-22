require "spec"
require "../src/join"

# Joining a JoobQUI server by token (`Vintage::Join`), against a fake server. The token here is made up.
module JoinSpec
  alias Join = Vintage::Join

  TOKEN = "jq_join_#{"ab" * 32}"

  class Server
    property status = 200
    property values = {"REDIS_URL" => "redis://queue.internal:6379", "JOOBQUI_PAYLOAD_KEYS" => "k1:abc", "SESSION_SECRET" => "no"}
    property retry_after : Int32? = nil
    getter asked = [] of String?

    def etag : String
      %("#{@values.hash}")
    end

    def fetch : Join::Fetch
      ->(sent : String?) {
        @asked << sent
        return Join::Answer.new(@status, nil, "{}", @retry_after) unless @status == 200
        return Join::Answer.new(304, etag, "") if sent == etag
        Join::Answer.new(200, etag, {v: 1, values: @values}.to_json)
      }
    end
  end

  class Clock
    property now : Time::Instant = Time.instant

    def proc : Proc(Time::Instant)
      -> { @now }
    end
  end

  # A join that has run longer than the settle time, unless *settled* is false.
  def self.join(server : Server, operator = Set(String).new, settled = true) : Join
    clock = Clock.new
    join = Join.new("https://jobs.example", TOKEN, operator, server.fetch, clock.proc)
    clock.now += Join::RESTART_SETTLE + 1.second if settled
    join
  end

  def self.no_pause : Proc(Time::Span, Nil)
    ->(_span : Time::Span) { nil }
  end
end

private alias JS = JoinSpec

describe Vintage::Join do
  it "is asked for by either variable, and needs both, an https address and a join token" do
    JS::Join.requested?({"JOOBQUI_URL" => "https://q.example"}).should be_true
    JS::Join.requested?({"JOOBQUI_JOIN_TOKEN" => " "}).should be_false
    JS::Join.requested?({} of String => String).should be_false
    expect_raises(JS::Join::Invalid, /both needed/) { JS::Join.from_env({"JOOBQUI_JOIN_TOKEN" => JS::TOKEN}) }
    expect_raises(JS::Join::Invalid, /not a join token/) { JS::Join.from_env({"JOOBQUI_URL" => "https://q.example", "JOOBQUI_JOIN_TOKEN" => "jq_abc"}) }
    expect_raises(JS::Join::Invalid, /https/) { JS::Join.origin("http://q.example") }
    expect_raises(JS::Join::Invalid, /without a path/) { JS::Join.origin("https://q.example/ui") }
    JS::Join.origin("https://Q.example:8443/").should eq "https://Q.example:8443"
    JS::Join.origin("http://127.0.0.1:4000").should eq "http://127.0.0.1:4000"
  end

  it "removes the address and the token from the environment, and never prints the token" do
    env = {"JOOBQUI_URL" => "https://q.example", "JOOBQUI_JOIN_TOKEN" => JS::TOKEN, "PORT" => "4000"}
    join = JS::Join.from_env(env)
    env.should eq({"PORT" => "4000"})
    join.inspect.should_not contain JS::TOKEN
    join.to_s.should eq "Vintage::Join(https://q.example)"
  end

  it "fills what the environment leaves unset, from the names it takes only" do
    server = JS::Server.new
    env = {} of String => String
    JS.join(server).start(env, pause: JS.no_pause).should eq %w[REDIS_URL JOOBQ_PAYLOAD_KEYS]
    env.should eq({"REDIS_URL" => "redis://queue.internal:6379", "JOOBQ_PAYLOAD_KEYS" => "k1:abc"})
  end

  it "lets the environment win, and skips a value with a control character" do
    server = JS::Server.new
    server.values = {"REDIS_URL" => "redis://theirs", "REDIS_PASS" => "a\nb"}
    env = {"REDIS_URL" => "redis://mine"}
    JS.join(server).start(env, pause: JS.no_pause).should be_empty
    env.should eq({"REDIS_URL" => "redis://mine"})
  end

  it "never shows a bundle's values" do
    JS::Join.parse(%({"v":1,"values":{"REDIS_PASS":"hunter2"}}), nil).inspect.should eq "Join::Bundle([redacted])"
  end

  it "refuses another bundle version and an unreadable answer" do
    expect_raises(JS::Join::Unavailable, /another version/) { JS::Join.parse(%({"v":2,"values":{}}), nil) }
    expect_raises(JS::Join::Unavailable, /cannot be read/) { JS::Join.parse("<html>", nil) }
  end

  it "says why the server refused, and waits for one that is away" do
    server = JS::Server.new
    server.status = 401
    expect_raises(JS::Join::Revoked, /refused the join token/) { JS.join(server).start({} of String => String, pause: JS.no_pause) }
    server.status = 404
    expect_raises(JS::Join::Invalid, /does not serve/) { JS.join(server).start({} of String => String, pause: JS.no_pause) }
    server.status = 503
    pauses = [] of Time::Span
    pause = ->(span : Time::Span) { pauses << span; server.status = 200 if pauses.size == 2; nil }
    JS.join(server).start({} of String => String, pause: pause).should_not be_empty
    pauses.should eq [1.second, 2.seconds]
    server.status = 503
    expect_raises(JS::Join::Unavailable, /answered 503/) { JS.join(server).start({} of String => String, wait: 0.seconds, pause: JS.no_pause) }
  end

  it "starts on its own Redis when the server refuses the connection or is away" do
    {403, 404, 503}.each do |status|
      server = JS::Server.new
      server.status = status
      env = {"REDIS_URL" => "redis://mine"}
      JS.join(server).start_or_own(env, wait: 0.seconds, pause: JS.no_pause).should be_nil
      env.should eq({"REDIS_URL" => "redis://mine"})
    end
  end

  it "does not start without a Redis of its own when the server refuses or is away" do
    server = JS::Server.new
    {403 => JS::Join::Invalid, 503 => JS::Join::Unavailable}.each do |status, error|
      server.status = status
      expect_raises(error) { JS.join(server).start_or_own({"REDIS_URL" => " "}, wait: 0.seconds, pause: JS.no_pause) }
    end
  end

  it "does not start with a revoked token, even with a Redis of its own" do
    server = JS::Server.new
    server.status = 401
    expect_raises(JS::Join::Revoked) { JS.join(server).start_or_own({"REDIS_URL" => "redis://mine"}, pause: JS.no_pause) }
  end

  it "still follows a server it could not join: a revoked token ends it, and so does a bundle that gives more" do
    {401 => "join token was refused", 200 => "settings for workers changed"}.each do |status, why|
      server = JS::Server.new
      server.status = 403
      join = JS.join(server, operator: Set{"REDIS_URL"})
      join.start_or_own({"REDIS_URL" => "redis://mine"}, pause: JS.no_pause)
      ended = [] of String
      on_end = ->(reason : String) { ended << reason; nil }
      3.times { join.refresh(on_end).should be_false }

      server.status = status
      2.times { join.refresh(on_end).should be_false }
      join.refresh(on_end).should be_true
      ended.first.should contain why
    end
  end

  it "ends the process only after three answers in a row say the bundle changed" do
    server = JS::Server.new
    join = JS.join(server)
    join.start({} of String => String, pause: JS.no_pause)
    ended = [] of String
    on_end = ->(why : String) { ended << why; nil }

    join.refresh(on_end).should be_false
    server.asked.last.should eq server.etag # asked with the ETag it holds

    server.values = server.values.merge({"REDIS_URL" => "redis://moved:6379"})
    join.refresh(on_end).should be_false
    join.next_wait.should eq JS::Join::CONFIRM_EVERY
    join.refresh(on_end).should be_false
    join.refresh(on_end).should be_true
    ended.size.should eq 1
    ended.first.should contain "settings for workers changed"
    ended.first.should_not contain "moved"
  end

  it "starts counting again when the answers stop agreeing" do
    server = JS::Server.new
    join = JS.join(server)
    join.start({} of String => String, pause: JS.no_pause)
    old = server.values
    on_end = ->(_why : String) { raise "must not end" }
    2.times do
      server.values = old.merge({"REDIS_URL" => "redis://moved:6379"})
      2.times { join.refresh(on_end).should be_false }
      server.values = old
      join.refresh(on_end).should be_false
    end
  end

  it "ignores a change of a name the environment set, or one it does not take" do
    server = JS::Server.new
    join = JS.join(server, operator: Set{"REDIS_URL"})
    join.start({"REDIS_URL" => "redis://mine"}, pause: JS.no_pause)
    server.values = server.values.merge({"REDIS_URL" => "redis://moved", "SESSION_SECRET" => "other"})
    on_end = ->(_why : String) { raise "must not end" }
    4.times { join.refresh(on_end).should be_false }
  end

  it "does not end for a change before it has run the settle time" do
    server = JS::Server.new
    join = JS.join(server, settled: false)
    join.start({} of String => String, pause: JS.no_pause)
    server.values = {"REDIS_URL" => "redis://moved"}
    on_end = ->(_why : String) { raise "must not end" }
    5.times { join.refresh(on_end).should be_false }
  end

  it "ends after three refusals in a row, and not for one" do
    server = JS::Server.new
    join = JS.join(server, settled: false)
    join.start({} of String => String, pause: JS.no_pause)
    ended = [] of String
    on_end = ->(why : String) { ended << why; nil }

    server.status = 401
    join.refresh(on_end).should be_false
    server.status = 200
    join.refresh(on_end).should be_false
    server.status = 401
    2.times { join.refresh(on_end).should be_false }
    join.refresh(on_end).should be_true
    ended.first.should contain "join token was refused"
    ended.first.should_not contain JS::TOKEN
  end

  it "keeps what it has while the server is away, and waits as a 429 says" do
    server = JS::Server.new
    join = JS.join(server)
    join.start({} of String => String, pause: JS.no_pause)
    on_end = ->(_why : String) { raise "must not end" }
    server.status = 500
    5.times { join.refresh(on_end).should be_false }
    server.status = 429
    server.retry_after = 45
    join.refresh(on_end).should be_false
    join.next_wait.should eq 45.seconds
    join.next_wait.should eq JS::Join::REFRESH
  end
end
