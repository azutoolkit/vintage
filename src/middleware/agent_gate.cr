module Vintage
  # Stands in front of everything an agent calls (`/mcp` and `/api/v1`): `Azu::Handler::AgentGate` with Vintage's
  # tokens, limits and wording. A request gets past it only with the token of an active agent, which then is the
  # request's principal (`Agents::Principal`). It answers before the request body is read and before the router
  # says which paths exist. These paths never look at a cookie, so a browser that is signed in to Vintage cannot
  # be made to act as an agent, and the form-token check does not apply to them.
  class AgentGate < Azu::Handler::AgentGate
    MCP    = "/mcp"
    API    = "/api/v1/"
    PUBLIC = {"/api/v1/openapi.json"}

    def self.guarded?(path : String) : Bool
      (path == MCP || path.starts_with?(API)) && !PUBLIC.includes?(path)
    end

    def self.build : self
      base = URI.parse(Address.base)
      new(
        paths: [MCP, API], public_paths: PUBLIC.to_a, prefix: Agents::Token::PREFIX,
        # A browser names its origin; an agent does not. Only Vintage's own pages may (DNS rebinding).
        allowed_origins: [Address.base, "#{base.scheme}://#{base.host}"],
        rate_limits: Agents::RateLimit::CALLS, failure_limits: Agents::RateLimit::FAILURES,
        store: Agents::RateLimit.store, realm: "vintage",
        unauthorized_message: "Send the agent's token as `Authorization: Bearer <token>`. An owner makes one under Settings, Agents.",
        on_seen: ->(principal : Azu::Auth::Agent, _context : HTTP::Server::Context) {
          principal.as?(Agents::Principal).try { |caller| Agents::Registry.seen(caller.agent) }
          nil
        },
      ) do |token, _context|
        Agents::Registry.authenticate(token).try { |agent| Agents::Principal.new(agent) }
      end
    end

    # Runs the rest of the chain and makes sure an error leaves in the API's own shape. The framework answers a
    # body it cannot read, an unknown path or a crash with its own page; an agent gets `{"error": ...}` every time.
    def call_next(context : HTTP::Server::Context)
      return super unless context.principal?.is_a?(Agents::Principal)
      response = context.response
      original = response.output
      buffer = IO::Memory.new
      response.output = buffer
      begin
        super
      ensure
        response.output = original
      end
      body = buffer.to_s
      if response.status_code >= 400 && !body.starts_with?(%({"error":))
        code, message = Api::Error.wording(response.status_code, body)
        body = {error: {code: code, message: message}}.to_json
        response.content_type = "application/json"
      end
      response.print(body)
    end

    # A missing or unknown token, counted by the address Vintage's sign-in throttle sees (`AuthThrottle`, which
    # reads `AUTH_THROTTLE_TRUST_PROXY`), not the one azu's `trusted_proxies` would give.
    private def unknown(context : HTTP::Server::Context) : Nil
      request = context.request
      address = AuthThrottle.client_address(request)
      if wait = over?("agent-auth:#{address}", @failure_limits)
        return too_many(context, wait)
      end
      given = request.headers["Authorization"]?.try(&.match(BEARER))
      Log.warn { "agents: refused #{request.method} #{request.path} from #{address}: #{given ? "unknown or revoked token" : "no token"}" }
      context.response.headers["WWW-Authenticate"] = %(Bearer realm="vintage")
      refuse(context, 401, "unauthorized", @unauthorized_message)
    end
  end
end
