module Vintage
  # Writes down who looks at this deployment through azu's remote dashboard (`azu/dev/remote`), which is off unless
  # `REMOTE_DASHBOARD_PEOPLE` lists somebody, and what they change where `REMOTE_DASHBOARD_EDIT` allows it. Azu calls it before it
  # shows or changes anything, and does neither when it raises, so a record that cannot be written is an error here, never a log line.
  module DashboardSessions
    alias Event = Azu::Instrumentation::AuditEvent

    Log = ::Log.for("vintage.dashboard")

    # While the dashboard is off azu is not asked for audit events at all: they would be built for every write request.
    def self.install(config : Azu::Configuration) : Nil
      dashboard = config.remote_dashboard
      return unless dashboard.enabled?
      # the deployment is the address people know, and `azu connect vintage` finds it
      dashboard.url = Address.base if dashboard.url.empty?
      dashboard.app_name = "Vintage" unless ENV["REMOTE_DASHBOARD_APP"]?.presence
      config.on_audit { |event| record(event) }
    end

    def self.record(event : Event) : Nil
      case event.action
      when "dashboard.session_start" then started(event)
      when "dashboard.session_end"   then ended(event)
      when "dashboard.change"        then changing(event)
      when "dashboard.change_result" then changed(event)
      end
    end

    private def self.started(event : Event) : Nil
      details = event.details
      DashboardSession.new(event.request_id.not_nil!, event.principal.not_nil!.id, details["person_key"], details["approver"],
        details["approver_key"], details["approval"], details["reason"], details["ticket"]?, event.client_address).save!
    end

    private def self.ended(event : Event) : Nil
      session = DashboardSession.find_by(session_key: event.request_id.to_s)
      return Log.warn { "Dashboard session #{event.request_id} ended without a record of its start" } unless session
      session.ended_at = Time.utc
      session.ended_because = event.error_code
      session.save!
    end

    # Before the change is made.
    private def self.changing(event : Event) : Nil
      details = event.details
      DashboardChange.new(details["change"], event.request_id.not_nil!, event.principal.not_nil!.id, details["kind"], details["what"],
        details["signed_by"], details["signed_key"]).save!
    end

    private def self.changed(event : Event) : Nil
      change = DashboardChange.find_by(change_key: event.details["change"])
      return Log.warn { "Dashboard change #{event.details["change"]} ended without a record of its start" } unless change
      change.finished_at = Time.utc
      change.succeeded = event.outcome.succeeded?
      change.error = event.error_code
      change.save!
    end
  end
end
