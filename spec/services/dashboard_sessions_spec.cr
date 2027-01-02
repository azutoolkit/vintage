require "../spec_helper"

private DETAILS = {"approval" => "a1b2", "approver" => "sam", "approver_key" => "SHA256:sam", "person_key" => "SHA256:ana", "reason" => "Checkout answers 500"}

private def event(action : String, ended : String? = nil, details = DETAILS) : Azu::Instrumentation::AuditEvent
  Azu::Instrumentation::AuditEvent.new(action, ended ? "DELETE" : "POST", nil, "/session", Azu::Auth::Identity.new("ana", "ana"), 200,
    Azu::Instrumentation::AuditOutcome::Succeeded, ended, 2.seconds, "session-1", ended ? nil : "127.0.0.1", details)
end

private def change(action : String, outcome = Azu::Instrumentation::AuditOutcome::Pending, code : String? = nil) : Azu::Instrumentation::AuditEvent
  details = DETAILS.merge({"change" => "change-1", "kind" => "tasks", "what" => "github:poll", "signed_by" => "sam", "signed_key" => "SHA256:sam"})
  Azu::Instrumentation::AuditEvent.new(action, "POST", nil, "/changes", Azu::Auth::Identity.new("ana", "ana"), 200, outcome, code, 2.seconds,
    "session-1", nil, details)
end

private def configuration(enabled : Bool) : Azu::Configuration
  Azu::Configuration.new.tap do |config|
    config.env = Azu::Environment::Test
    config.remote_dashboard = Azu::Dev::Remote::Configuration.new(enabled)
    config.remote_dashboard.url = "https://vintage.example.com"
  end
end

describe Vintage::DashboardSessions do
  it "writes down who looks, who approved it and why, and then how it ended" do
    Vintage::DashboardSessions.record(event("dashboard.session_start", details: DETAILS.merge({"ticket" => "OPS-7"})))

    session = DashboardSession.all.first
    {session.session_key, session.person, session.person_key}.should eq({"session-1", "ana", "SHA256:ana"})
    {session.approver, session.approver_key, session.approval}.should eq({"sam", "SHA256:sam", "a1b2"})
    {session.reason, session.ticket, session.client_address}.should eq({"Checkout answers 500", "OPS-7", "127.0.0.1"})
    session.ended_at.should be_nil

    Vintage::DashboardSessions.record(event("dashboard.session_end", ended: "idle"))

    session = DashboardSession.all.first
    session.ended_because.should eq("idle")
    session.ended_at.should_not be_nil
    DashboardSession.count.should eq(1)
  end

  it "writes down a change before it is made, and then how it went" do
    Vintage::DashboardSessions.record(change("dashboard.change"))

    made = DashboardChange.all.first
    {made.change_key, made.session_key, made.person}.should eq({"change-1", "session-1", "ana"})
    {made.kind, made.what, made.signed_by, made.signed_key}.should eq({"tasks", "github:poll", "sam", "SHA256:sam"})
    {made.finished_at, made.succeeded}.should eq({nil, nil})

    Vintage::DashboardSessions.record(change("dashboard.change_result", Azu::Instrumentation::AuditOutcome::Failed, "timeout"))

    made = DashboardChange.all.first
    {made.succeeded, made.error}.should eq({false, "timeout"})
    made.finished_at.should_not be_nil
    DashboardChange.count.should eq(1)
  end

  it "raises when a change cannot be written down, so that azu does not make it" do
    Vintage::DashboardSessions.record(change("dashboard.change"))
    expect_raises(Exception) { Vintage::DashboardSessions.record(change("dashboard.change")) }
  end

  it "ignores every other audit event" do
    Vintage::DashboardSessions.record(event("review.approve"))
    DashboardSession.count.should eq(0)
  end

  it "raises when the record cannot be written, so that azu lets nobody in" do
    Vintage::DashboardSessions.record(event("dashboard.session_start"))
    expect_raises(Exception) { Vintage::DashboardSessions.record(event("dashboard.session_start")) }
  end

  it "asks azu for audit events only while the dashboard is on" do
    off, on = configuration(false), configuration(true)
    Vintage::DashboardSessions.install(off)
    Vintage::DashboardSessions.install(on)

    off.emit_audit!(event("dashboard.session_start"))
    DashboardSession.count.should eq(0)
    off.audit.enabled?.should be_false

    on.emit_audit!(event("dashboard.session_start"))
    DashboardSession.count.should eq(1)
  end

  it "names the deployment after the address of this Vintage, unless it was given another name" do
    config = configuration(true)
    config.remote_dashboard.url = ""
    Vintage::DashboardSessions.install(config)
    {config.remote_dashboard.url, config.remote_dashboard.app_name}.should eq({Vintage::Address.base, "Vintage"})

    named = configuration(true)
    Vintage::DashboardSessions.install(named)
    named.remote_dashboard.url.should eq "https://vintage.example.com"
  end

  it "is off by default, and does not start with nobody on its list" do
    Azu::CONFIG.remote_dashboard.enabled?.should be_false

    config = configuration(true)
    Vintage::DashboardSessions.install(config)
    config.remote_dashboard.problem.to_s.should contain("REMOTE_DASHBOARD_PEOPLE")
  end
end
