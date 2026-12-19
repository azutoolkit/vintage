module Vintage
  # Sends a signed-out visitor to the sign-in page for everything that is not public, and remembers where a
  # page request was going. Endpoints still check for themselves; this is what makes a missed check fail closed.
  class SignInGate
    include HTTP::Handler

    PUBLIC_PATHS    = {"/", "/login", "/register", "/health", "/favicon.ico", "/mcp", "/setup"}
    PUBLIC_PREFIXES = {"/auth/", "/setup/", "/webhooks/", "/assets/", "/api/", "/dev-dashboard", "/spark"}

    def self.public?(path : String) : Bool
      PUBLIC_PATHS.includes?(path) || PUBLIC_PREFIXES.any? { |prefix| path.starts_with?(prefix) }
    end

    def call(context : HTTP::Server::Context)
      request = context.request
      session = Session.session.current_session
      return call_next(context) if session.authenticated? || SignInGate.public?(request.path)

      session.return_to = SocialAuth.safe_path(request.resource) if request.method == "GET"
      context.response.status_code = 303
      context.response.headers["Location"] = "/login"
      context.response.headers["Cache-Control"] = "no-store"
    end
  end
end
