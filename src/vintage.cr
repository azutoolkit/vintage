# Load .env, .env.<CRYSTAL_ENV> and .env.local from the working directory before azu is required: Azu::CONFIG
# reads PORT, HOST and CRYSTAL_ENV when it is created. A variable already in the process environment always
# wins, so a container that injects real values is unaffected. See docs/reference/configuration/env.md in azu.
require "./version"
require "azu/env"
Azu::Env.load_all
require "azu"
# The development dashboard and performance monitor live behind azu/dev (needs azu >= 0.5.118).
require "azu/dev"
# The same dashboard for listed people on other machines: a private listener, off unless REMOTE_DASHBOARD_PEOPLE names them.
require "azu/dev/remote"
# MCP tools from the /api/v1 endpoints (`mcp_tool`), served at /mcp by Mcp.handler.
require "azu/mcp"
# Durable runs (JoobQ workflows in Redis): the watch of an agent's task and the build of a proof.
require "azu/runs"
require "./initializers/**"
# Only the schema: src/db/seed.cr would run on every boot, and `azu db:migrate` requires the migrations itself.
require "./db/schema"

# Azu Framework Application
# Docs: https://azutoolkit.org
module Vintage
  include Azu

  configure do |c|
    c.templates.path = "./public/templates"
  end

  # Email-and-password accounts exist for development and the specs. A deployed Vintage (production, staging)
  # signs people in with GitHub only: the password routes answer 404 there.
  def self.local_accounts? : Bool
    !Azu::CONFIG.strict_environment?
  end

  Azu::Handler::CSRF.configure do |csrf|
    csrf.strategy = Azu::Handler::CSRF::Strategy::SignedDoubleSubmit
    # CSRF_SECRET comes from the environment or the git-ignored .env. Development falls back to a random key per
    # process (forms break behind several processes); production refuses to boot without it.
    csrf.secret_key = Azu::Env.secret("CSRF_SECRET")
  end

  # GitHub posts webhooks without a browser or a cookie; each one is checked by its HMAC signature instead.
  Azu::Handler::CSRF.exempt("/webhooks/github")

  # A typed array: handing Azu an array of a union of handler classes as Array(HTTP::Handler) corrupts it
  # in optimized builds (IndexError / SIGSEGV at boot).
  def self.handlers : Array(HTTP::Handler)
    [
      # First: an agent's call is settled by its token before anything reads a cookie or a body.
      AgentGate.build,
      # /mcp: the tools are the /api/v1 endpoints, called through the router as the agent the gate let in.
      Mcp.handler,
      Azu::Handler::CSRF.default, # the instance configured above signs the tokens the forms render
      Azu::Handler::RequestId.new,
      Session::SessionHandler(UserSession).new(Session.session),
      *dev_handlers,
      # In place of azu's Logger, which prints query strings. Outside Rescuer, as in azu's default_handlers: it logs
      # the status the Rescuer set (a 404, not a 200).
      RequestLog.new,
      Azu::Handler::Rescuer.new,
      # HSTS only when this app terminates TLS itself (Azu::CONFIG.tls?); a TLS-terminating proxy must add it.
      Azu::Handler::SecurityHeaders.new(hsts: Azu::CONFIG.tls?),
      SignInGate.new,
      # Static files from public/: a missing file falls through to the router, so azu's own 404 answers it
      # (a handler used as a route has no next handler and would answer with a bare text/plain 404).
      # except: never serves /templates from public/ (the Jinja sources), whatever the case, encoding or dot segments
      # of the path; routes of your own under /templates still work, the router answers them.
      Azu::Handler::Static.new(except: ["/templates"]),
    ] of HTTP::Handler
  end

  # Development tooling (query dashboard, performance monitor); decided when the app boots, so a
  # production process never serves it. This is the one place that wires it. The dashboard reads the
  # requests that Azu::CONFIG.performance_monitor records, which exists when PERFORMANCE_MONITORING=true
  # (.env.development sets it); mounting that same monitor is what fills the dashboard.
  def self.dev_handlers : Array(HTTP::Handler)
    return [] of HTTP::Handler unless Azu::CONFIG.env.development?

    handlers = [Azu::Handler::DevDashboard.new] of HTTP::Handler
    if monitor = Azu::CONFIG.performance_monitor
      handlers << monitor
    end
    handlers
  end
end

require "./mailers/**"
require "./models/**"
require "./requests/**"
require "./validators/**"
require "./services/**"
require "./policies/**"
require "./components/**"
require "./middleware/**"
require "./channels/**"
require "./responses/**"
require "./pages/**"
require "./endpoints/**"
# Last, they use all of it: what `azu task` runs here, and a listed person in production (azu/dev/remote, edit mode).
require "./tasks/**"

# After the services: who looks through the remote dashboard is written down before it opens.
Vintage::DashboardSessions.install(Azu::CONFIG)
