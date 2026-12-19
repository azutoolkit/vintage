module Vintage
  # Stands in front of everything an agent calls (`/mcp` and `/api/v1`). A request gets past it only with the
  # token of an active agent, which then is the request's principal. It answers before the request body is read
  # and before the router says which paths exist. These paths never look at a cookie, so a browser that is
  # signed in to Vintage cannot be made to act as an agent, and the form-token check does not apply to them.
  class AgentGate
    include HTTP::Handler

    MCP    = "/mcp"
    API    = "/api/v1/"
    PUBLIC = {"/api/v1/openapi.json"}
    BEARER = /\ABearer +(\S+)\s*\z/i

    def self.guarded?(path : String) : Bool
      (path == MCP || path.starts_with?(API)) && !PUBLIC.includes?(path)
    end

    def call(context : HTTP::Server::Context)
      request = context.request
      return call_next(context) unless AgentGate.guarded?(request.path)
      # A browser names its origin; an agent does not. One that names another site's is refused (DNS rebinding).
      return refuse(context, 403, "forbidden_origin", "This endpoint is not for web pages of other sites.") if foreign_origin?(request)

      token = request.headers["Authorization"]?.try { |value| value.match(BEARER).try(&.[1]) }
      agent = token.try { |given| Agents::Registry.authenticate(given) }
      unless agent
        address = AuthThrottle.client_address(request)
        if wait = Agents::RateLimit.failure(address)
          return too_many(context, wait)
        end
        Log.warn { "agents: refused #{request.method} #{request.path} from #{address}: #{token ? "unknown or revoked token" : "no token"}" }
        context.response.headers["WWW-Authenticate"] = %(Bearer realm="vintage")
        return refuse(context, 401, "unauthorized", "Send the agent's token as `Authorization: Bearer <token>`. An owner makes one under Settings, Agents.")
      end
      if wait = Agents::RateLimit.call(agent)
        return too_many(context, wait)
      end

      Agents::Registry.seen(agent)
      context.principal = Agents::Principal.new(agent)
      answer(context)
    end

    # Runs the rest of the chain and makes sure an error leaves in the API's own shape. The framework answers a
    # body it cannot read, an unknown path or a crash with its own page; an agent gets `{"error": ...}` every time.
    private def answer(context : HTTP::Server::Context) : Nil
      response = context.response
      context.request.headers["Accept"] = "application/json"
      original = response.output
      buffer = IO::Memory.new
      response.output = buffer
      begin
        call_next(context)
      ensure
        response.output = original
      end
      body = buffer.to_s
      if response.status_code >= 400 && !body.starts_with?(%({"error":))
        code, message = Api::Error.wording(response.status_code, body)
        body = {error: {code: code, message: message}}.to_json
        response.content_type = "application/json"
      end
      response.headers["Cache-Control"] = "no-store"
      response.print(body)
    end

    private def foreign_origin?(request : HTTP::Request) : Bool
      origin = request.headers["Origin"]?.try(&.strip).presence || return false
      host = URI.parse(origin).host rescue nil
      own = [URI.parse(Address.base).host, request.headers["Host"]?.try(&.split(':').first)].compact
      host.nil? || !own.includes?(host)
    end

    private def too_many(context : HTTP::Server::Context, wait : Int32) : Nil
      context.response.headers["Retry-After"] = wait.to_s
      refuse(context, 429, "too_many_requests", "Too many calls. Try again in #{wait} seconds.")
    end

    private def refuse(context : HTTP::Server::Context, status : Int32, code : String, message : String) : Nil
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response.print({error: {code: code, message: message}}.to_json)
    end
  end
end
