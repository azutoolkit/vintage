# Seed: demo_agents (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Three agents for the demo organization, and one review opened by an agent with an instruction waiting in a
# thread. The tokens made here are thrown away: to connect one of these agents, give it a new token under
# Settings, Agents. Safe to run again.
require "../../../vintage"

module DemoAgents
  WORKER = <<-TS
    import { defaultRetryPolicy, delayFor } from "../http/retryPolicy";

    export interface Job {
      id: string;
      run: () => Promise<void>;
    }

    // Runs a job, and again after a growing pause when it fails.
    export async function work(job: Job): Promise<void> {
      for (let attempt = 1; ; attempt++) {
        try {
          await job.run();
          return;
        } catch (error) {
          console.warn(`job ${job.id} failed on attempt ${attempt}`, error);
          await new Promise((resolve) => setTimeout(resolve, delayFor(defaultRetryPolicy, attempt)));
        }
      }
    }

    TS

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_agents: run demo_organization first")
    return puts("Seed demo_agents: already there") if Agent.exists?(organization_id: organization.id.not_nil!)
    host = Vintage::Hosts::Local.new(Azu::Env.fetch(Vintage::Hosts::LOCAL, "data/local"))
    Vintage::Hosts.current = host
    Vintage::Background.inline = true

    refactor = agent(organization, "refactor-agent", "mchen")
    agent(organization, "docs-agent", "priya", %w[docs])
    retired = agent(organization, "deps-agent", "dkim", %w[platform infra])
    Vintage::Agents::Registry.revoke(retired, "@dev") if retired

    review(host, organization, refactor) if refactor
    puts "Seed demo_agents: #{Agent.where(organization_id: organization.id.not_nil!).count} agents in #{organization.login}"
  end

  private def self.agent(organization : Organization, name : String, supervisor : String, repositories : Array(String)? = nil) : Agent?
    member = Membership.find_by(organization_id: organization.id.not_nil!, login: supervisor) || return
    ids = repositories.try do |names|
      Repository.where(organization_id: organization.id.not_nil!, name: names).all.map(&.id.not_nil!)
    end
    Vintage::Agents::Registry.create(organization, "@dev", name, member, ids).agent
  end

  # The agent's review of the web repository, and a reviewer's instruction it has not picked up.
  private def self.review(host, organization : Organization, agent : Agent) : Nil
    repository = Repository.find_by(organization_id: organization.id.not_nil!, name: "web") || return
    workshop = Vintage::Hosts::Workshop.for(host, repository)
    return unless workshop.tip("main")
    workshop.commit("agent/queue-retries", "Queue worker: retry failed jobs with backoff", {"src/queue/worker.ts" => WORKER},
      from: "main", author: "refactor-agent", at: 50.minutes.ago)
    author = Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id)
    opened = Vintage::Reviews::Submit.new.open(repository, author, "Retry failed queue jobs with backoff", "agent/queue-retries",
      intent: "The queue worker runs a failed job again after a pause that doubles with every attempt, using the HTTP client's retry policy.",
      why: "A job that failed once was dropped, so a short outage of the mail provider lost every message queued during it.",
      claims: Vintage::Reviews::Claims.parse(<<-CLAIMS))
        A failed job is run again after a pause src/queue/worker.ts:16
        The pause doubles with every attempt src/queue/worker.ts:16
        A job that succeeds is never run twice src/queue/worker.ts:13
        CLAIMS
    review = Review.find!(opened.review.id)
    revision = Revision.find!(opened.revision.id)
    at = 48.minutes.ago
    Review.where(id: review.id.not_nil!).update_all(created_at: at, updated_at: at)
    Revision.where(id: revision.id.not_nil!).update_all(created_at: at, updated_at: at)
    return unless revision.ready?

    file = RevisionFile.find_by(revision_id: revision.id.not_nil!, path: "src/queue/worker.ts") || return
    line = file.to_change.hunks.flat_map(&.lines).find { |row| row.kind.add? && row.text.includes?("for (let attempt") }.try(&.new_no) || return
    Vintage::Threads::Open.new.call(review, revision, Vintage::Reviews::Author.new(Review::USER, "jonas"),
      "This retries for ever. Stop after the policy's `attempts` and let the last error out, so a poisoned job ends up in the dead-letter queue.",
      "src/queue/worker.ts", "new", line, instruct: true)
  end
end

DemoAgents.run
