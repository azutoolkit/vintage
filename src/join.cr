require "http/client"
require "json"
require "log"
require "openssl"
require "socket"
require "uri"

module Vintage
  # A Vintage started with `JOOBQUI_URL` and a join token (`JOOBQUI_JOIN_TOKEN`, made in JoobQUI's Settings →
  # Workers) takes its Redis connection and job payload keys from that JoobQUI server
  # (`GET /api/v1/worker-join/config`) instead of being given them: `src/main.cr` asks before anything reads the
  # configuration, and `apply` fills every name the environment leaves unset (the environment always wins).
  # Then it follows the server: every `REFRESH` it asks again with `If-None-Match`, and once `CONFIRMATIONS`
  # answers in a row say the same (a changed bundle, or a refused token) the process ends, so its host starts
  # it again with what the server says now. A revoked token therefore keeps Vintage from starting. A server that
  # is away, or will not serve this connection, does not, when the environment names a Redis (`start_or_own`).
  #
  # Both variables are removed from the environment as soon as they are read, so no child process inherits the
  # token. It is never logged, nor is anything from the bundle.
  #
  # Standard library only: it runs before Azu and JoobQ are loaded. The server side is JoobQUI's
  # `Resources::WorkerJoin`; this is the client its own `--worker` has (`Bootstrap::Join`).
  class Join
    URL_ENV   = "JOOBQUI_URL"
    TOKEN_ENV = "JOOBQUI_JOIN_TOKEN"
    PATH      = "/api/v1/worker-join/config"
    FORMAT    = /\Ajq_join_[0-9a-f]{64}\z/
    REFRESH   = 60.seconds
    # How many answers in a row must agree before a change or a refusal is acted on, and how often the server is
    # asked while they are being counted: during a rollout some replicas still answer the old bundle.
    CONFIRMATIONS = 3
    CONFIRM_EVERY = 10.seconds
    # The least a process runs before a change of settings ends it.
    RESTART_SETTLE = 5.minutes
    # How long the first fetch waits for the server.
    WAIT = 60.seconds
    # The most of an answer that is read (a bundle is a few kilobytes).
    MAX_BYTES = 1 << 20

    # What Vintage takes from a bundle: where Redis is and the keys of encrypted job arguments. Nothing else a
    # bundle carries is applied.
    TAKEN = %w[REDIS_URL REDIS_HOST REDIS_PORT REDIS_PASS REDIS_USER REDIS_TLS REDIS_TLS_VERIFY REDIS_CA_FILE
      REDIS_POOL_SIZE REDIS_POOL_TIMEOUT JOOBQ_PAYLOAD_KEYS JOOBQ_PAYLOAD_KEY]
    # JoobQUI's names for the payload keys, and the names JoobQ reads them under.
    RENAMED = {"JOOBQUI_PAYLOAD_KEYS" => "JOOBQ_PAYLOAD_KEYS", "JOOBQUI_PAYLOAD_KEY" => "JOOBQ_PAYLOAD_KEY"}

    Log = ::Log.for("vintage.join")

    # What is wrong with the configuration (a bad address or token, a server that refuses). Never holds the token.
    class Invalid < Exception
    end

    # The server refused the token: revoked, expired or not one it knows.
    class Revoked < Exception
    end

    # The server could not be asked or did not answer usefully; trying again later may work.
    class Unavailable < Exception
    end

    # The server asked to slow down (`429`): ask again after *retry_after*.
    class Throttled < Unavailable
      getter retry_after : Time::Span

      def initialize(message : String, @retry_after : Time::Span)
        super(message)
      end
    end

    struct Bundle
      getter values : Hash(String, String)
      getter etag : String?

      def initialize(@values : Hash(String, String), @etag : String?)
      end

      def inspect(io : IO) : Nil
        io << "Join::Bundle([redacted])"
      end

      def to_s(io : IO) : Nil
        inspect(io)
      end
    end

    # What the last answers said that would end the process (a changed bundle, or nil: the token was refused), and
    # how many in a row said it.
    record Pending, bundle : Bundle?, count : Int32

    # One answer of the server: status, ETag, body and the `Retry-After` seconds of a `429`.
    record Answer, status : Int32, etag : String?, body : String, retry_after : Int32? = nil

    # Asks the server, sending the ETag held (nil: none).
    alias Fetch = Proc(String?, Answer)

    alias Env = Hash(String, String) | ENV.class

    class_property current : Join? = nil

    getter origin : String
    getter bundle : Bundle? = nil
    @finished = false
    @pending : Pending? = nil
    @asked_wait : Time::Span? = nil

    def self.set?(env : Env, name : String) : Bool
      !env[name]?.try(&.strip.presence).nil?
    end

    # Whether to join: either variable is set (both are then required).
    def self.requested?(env : Env = ENV) : Bool
      set?(env, URL_ENV) || set?(env, TOKEN_ENV)
    end

    # Reads the address and the token and removes both from *env*. Raises `Invalid`.
    def self.from_env(env : Env = ENV) : Join
      token = env[TOKEN_ENV]?.try(&.strip.presence)
      url = env[URL_ENV]?.try(&.strip.presence)
      env.delete(TOKEN_ENV)
      env.delete(URL_ENV)
      raise Invalid.new("#{URL_ENV} and #{TOKEN_ENV} are both needed to join a JoobQUI server; only one is set.") unless url && token
      raise Invalid.new("#{TOKEN_ENV} is not a join token (they start with jq_join_); make one in JoobQUI's Settings → Workers.") unless FORMAT.matches?(token)
      new(origin(url), token, env.keys.to_set)
    end

    # What `src/main.cr` does first: nothing unless a join is asked for; otherwise the first fetch, applied to
    # *env*. Without that server's answer Vintage starts on its own Redis if it has one; else, or when the token is
    # refused or malformed, the process ends with one line (never the token).
    def self.boot(env : Env = ENV) : Join?
      return unless requested?(env)
      join = from_env(env)
      taken = join.start_or_own(env) || return join
      Log.info { "Joined #{join.origin}: took #{taken.empty? ? "nothing (the environment sets everything)" : taken.join(", ")} from it." }
      join
    rescue ex : Invalid | Revoked | Unavailable
      STDERR.puts "vintage-server: cannot join the JoobQUI server: #{ex.message}"
      exit 1
    end

    # Whether *env* itself says where Redis is.
    def self.own_redis?(env : Env) : Bool
      set?(env, "REDIS_URL") || set?(env, "REDIS_HOST")
    end

    # The scheme, host and port of *url*: https, or http only to this host (a token must not cross a network in clear).
    def self.origin(url : String) : String
      uri = URI.parse(url) rescue raise Invalid.new("#{URL_ENV} is not a URL.")
      scheme = uri.scheme.try(&.downcase)
      host = uri.host.try(&.presence) || raise Invalid.new("#{URL_ENV} must be the server's address, such as https://jobs.example.com.")
      raise Invalid.new("#{URL_ENV} must be only the server's address, without a path or a query.") unless uri.path.in?("", "/") && uri.query.nil? && uri.user.nil?
      unless scheme == "https" || (scheme == "http" && loopback_host?(host))
        raise Invalid.new("#{URL_ENV} must be an https:// address (http:// only to this host): the join token must not travel in clear.")
      end
      "#{scheme}://#{uri.host}#{uri.port ? ":#{uri.port}" : ""}"
    end

    def self.loopback_host?(host : String) : Bool
      name = host.downcase.lchop('[').rchop(']')
      return true if name == "localhost"
      Socket::IPAddress.new(name, 0).loopback?
    rescue Socket::Error
      false
    end

    # *operator* holds the names the environment set itself: they are never taken from a bundle, so a change of
    # them on the server changes nothing here. *fetch* is the transport (specs pass one), *clock* what
    # `RESTART_SETTLE` is measured with.
    def initialize(@origin : String, token : String, @operator : Set(String) = Set(String).new, fetch : Fetch? = nil,
                   @clock : Proc(Time::Instant) = -> { Time.instant })
      @fetch = fetch || Join.http(@origin, token)
      @started = @clock.call
    end

    def inspect(io : IO) : Nil
      io << "Vintage::Join(" << @origin << ")"
    end

    def to_s(io : IO) : Nil
      inspect(io)
    end

    # The default transport. The token goes only in the Authorization header of a request to *origin*.
    def self.http(origin : String, token : String) : Fetch
      uri = URI.parse(origin)
      ->(etag : String?) {
        headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Accept" => "application/json", "User-Agent" => "vintage-worker"}
        headers["If-None-Match"] = etag if etag
        client = HTTP::Client.new(uri)
        client.connect_timeout = 10.seconds
        client.read_timeout = 15.seconds
        begin
          client.get(PATH, headers: headers) do |response|
            body = response.body_io?.try { |io| String.build { |text| IO.copy(io, text, MAX_BYTES + 1) } } || ""
            raise Unavailable.new("the server's answer is too large") if body.bytesize > MAX_BYTES
            Answer.new(response.status_code, response.headers["ETag"]?, body, response.headers["Retry-After"]?.try(&.strip.to_i?))
          end
        ensure
          client.close
        end
      }
    end

    # Asks once. nil when the server says the copy held (*etag*) is current.
    def fetch(etag : String? = nil) : Bundle?
      answer = begin
        @fetch.call(etag)
      rescue ex : Unavailable
        raise ex
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error | URI::Error
        raise Unavailable.new("#{@origin} could not be reached (#{ex.class.name})")
      end
      case answer.status
      when 200 then Join.parse(answer.body, answer.etag)
      when 304 then nil
      when 401 then raise Revoked.new("#{@origin} refused the join token: it was revoked, has expired or is not known there")
      when 403 then raise Invalid.new("#{@origin} refused to serve the join bundle over this connection (it needs HTTPS)")
      when 404 then raise Invalid.new("#{@origin} does not serve worker join tokens (is it a JoobQUI self-hosted server?)")
      when 429
        wait = (answer.retry_after || CONFIRM_EVERY.total_seconds.to_i).clamp(1, REFRESH.total_seconds.to_i * 5).seconds
        raise Throttled.new("#{@origin} asked this address to slow down (429; asking again in #{wait.total_seconds.to_i}s)", wait)
      else raise Unavailable.new("#{@origin} answered #{answer.status}")
      end
    end

    # A bundle as sent (version 1), kept to the names in `TAKEN`, the payload keys under the names JoobQ reads.
    def self.parse(body : String, etag : String?) : Bundle
      json = JSON.parse(body)
      raise Unavailable.new("the server sent a bundle of another version") unless json["v"]?.try(&.as_i?) == 1
      values = {} of String => String
      json["values"]?.try(&.as_h?).try &.each do |name, value|
        text = value.as_s? || next
        name = RENAMED[name]? || name
        values[name] = text if TAKEN.includes?(name)
      end
      Bundle.new(values, etag)
    rescue ex : JSON::ParseException | TypeCastError | KeyError
      raise Unavailable.new("the server sent a bundle that cannot be read")
    end

    # The first fetch: waits for the server (pauses 1 to 8 s, up to *wait*), then fills *env*. Returns the names
    # it filled. Raises `Revoked`, `Invalid`, or `Unavailable` once *wait* has passed.
    def start(env : Env = ENV, wait : Time::Span = WAIT,
              pause : Proc(Time::Span, Nil) = ->(span : Time::Span) { sleep span; nil }) : Array(String)
      deadline = Time.instant + wait
      delay = 1.second
      bundle = loop do
        begin
          break fetch || raise Unavailable.new("#{@origin} answered 304 to a first request")
        rescue ex : Unavailable
          span = ex.is_a?(Throttled) ? Math.max(delay, ex.retry_after) : delay
          raise ex if Time.instant + span > deadline
          Log.warn { "Fetching the join bundle failed (#{ex.message}); trying again in #{span.total_seconds.to_i}s" }
          pause.call(span)
          delay = Math.min(delay * 2, 8.seconds)
        end
      end
      @bundle = bundle
      Join.current = self
      apply(bundle, env)
    end

    # `start`, except that a server which is away or refuses the connection does not keep a Vintage with a Redis of
    # its own from starting: returns nil then, and the refreshes go on asking, as if the server had given nothing.
    # A refused token (`Revoked`) is raised all the same.
    def start_or_own(env : Env = ENV, wait : Time::Span = WAIT,
                     pause : Proc(Time::Span, Nil) = ->(span : Time::Span) { sleep span; nil }) : Array(String)?
      start(env, wait, pause)
    rescue ex : Invalid | Unavailable
      raise ex unless Join.own_redis?(env)
      Log.error { "Could not join the JoobQUI server: #{ex.message}. Starting with the Redis this environment sets; asking again every minute." }
      @bundle = Bundle.new({} of String => String, nil)
      Join.current = self
      nil
    end

    # Fills every name of *bundle* that *env* does not set. A value holding a control character is skipped: no
    # setting has one, and the environment cannot hold a NUL.
    def apply(bundle : Bundle, env : Env = ENV) : Array(String)
      bundle.values.compact_map do |name, value|
        next if @operator.includes?(name) || Join.set?(env, name)
        if value.each_char.any?(&.control?)
          Log.warn { "Ignored #{name} from the join bundle: its value holds a control character." }
          next
        end
        env[name] = value
        name
      end
    end

    # Whether moving from *old* to *fresh* changes a value this process took from the bundle.
    def changed?(old : Bundle, fresh : Bundle) : Bool
      names = (old.values.keys + fresh.values.keys).uniq.reject { |name| @operator.includes?(name) }
      names.any? { |name| old.values[name]? != fresh.values[name]? }
    end

    # One refresh. Calls *on_end* (with why) once `CONFIRMATIONS` answers in a row say the bundle changed (not
    # before `RESTART_SETTLE` after the start) or the token is refused; returns whether it did.
    def refresh(on_end : Proc(String, Nil)) : Bool
      old = @bundle || return false
      fresh = begin
        fetch(old.etag)
      rescue ex : Revoked
        return false unless confirmed?(nil)
        return finish("the join token was refused (#{ex.message})", on_end)
      end
      if fresh.nil? || !changed?(old, fresh)
        @pending = nil
        @bundle = fresh if fresh
        return false
      end
      return false unless confirmed?(fresh)
      return false if @clock.call - @started < RESTART_SETTLE
      finish("the JoobQUI server's settings for workers changed", on_end)
    rescue ex : Throttled
      # Not an answer about the bundle: the count stands, and the next ask waits as told.
      @asked_wait = ex.retry_after
      false
    rescue ex : Unavailable | Invalid
      @pending = nil
      Log.warn { "Could not refresh the join bundle (#{ex.message}); keeping the current configuration." }
      false
    end

    # How long to wait before the next refresh: sooner while answers are being confirmed; a `429`'s wait once.
    def next_wait(every : Time::Span = REFRESH) : Time::Span
      if asked = @asked_wait
        @asked_wait = nil
        return asked
      end
      pending = @pending
      pending && pending.count < CONFIRMATIONS ? Math.min(every, CONFIRM_EVERY) : every
    end

    # Refreshes in the background until the process is to end.
    def follow(on_end : Proc(String, Nil), every : Time::Span = REFRESH) : Nil
      spawn(name: "vintage-join") do
        until @finished
          sleep next_wait(every)
          begin
            refresh(on_end)
          rescue ex
            Log.warn { "The join bundle refresh failed (#{ex.class.name}); trying again." }
          end
        end
      end
    end

    private def finish(why : String, on_end : Proc(String, Nil)) : Bool
      @pending = nil
      @finished = true
      on_end.call(why)
      true
    end

    private def confirmed?(answer : Bundle?) : Bool
      previous = @pending
      same = previous && (answer && (held = previous.bundle) ? held.values == answer.values : answer.nil? && previous.bundle.nil?)
      count = previous && same ? previous.count + 1 : 1
      @pending = Pending.new(answer, count)
      count >= CONFIRMATIONS
    end
  end
end
