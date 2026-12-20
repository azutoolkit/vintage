# Seed: demo_proofs (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Two changes of refactor-agent in acme/web that say how they prove themselves: a fix whose test fails on main
# and passes with it (proved), and a fix whose test passes on main already (not proved, handed back to the
# agent). The demo repositories have no CI: the local host stands in for it and fails a commit whose
# `spec/local_ci_spec.txt` expects text a file lacks, so each change brings that file as its test.
# Safe to run again.
require "../../../vintage"

module DemoProofs
  CAPPED = <<-TS
    export interface RetryPolicy {
      attempts: number;
      baseDelayMs: number;
      maxDelayMs: number;
    }

    export const defaultRetryPolicy: RetryPolicy = { attempts: 3, baseDelayMs: 200, maxDelayMs: 5_000 };

    // Delay before the given attempt (1-based), never more than the policy's ceiling.
    export function delayFor(policy: RetryPolicy, attempt: number): number {
      return Math.min(policy.baseDelayMs * 2 ** (attempt - 1), policy.maxDelayMs);
    }

    export async function withRetry<T>(policy: RetryPolicy, run: () => Promise<T>): Promise<T> {
      let lastError: unknown;
      for (let attempt = 1; attempt <= policy.attempts; attempt++) {
        try {
          return await run();
        } catch (error) {
          lastError = error;
          await new Promise((resolve) => setTimeout(resolve, delayFor(policy, attempt)));
        }
      }
      throw lastError;
    }

    TS

  CAPPED_TEST = <<-TS
    import { delayFor } from "./retryPolicy";

    test("the delay stops growing at the ceiling", () => {
      expect(delayFor({ attempts: 20, baseDelayMs: 200, maxDelayMs: 5_000 }, 12)).toBe(5_000);
    });

    TS

  LAST_ERROR_TEST = <<-TS
    import { withRetry } from "./retryPolicy";

    test("the last error is thrown once the attempts are spent", async () => {
      await expect(withRetry({ attempts: 2, baseDelayMs: 0 }, () => Promise.reject(new Error("down")))).rejects.toThrow("down");
    });

    TS

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_proofs: run demo_organization first")
    agent = Agent.find_by(organization_id: organization.id.not_nil!, name: "refactor-agent") || return puts("Seed demo_proofs: run demo_agents first")
    repository = Repository.find_by(organization_id: organization.id.not_nil!, name: "web") || return
    return puts("Seed demo_proofs: already there") if Proof.exists?(repository_id: repository.id.not_nil!)
    host = Vintage::Hosts::Local.new(Azu::Env.fetch(Vintage::Hosts::LOCAL, "data/local"))
    Vintage::Hosts.current = host
    Vintage::Background.inline = true
    workshop = Vintage::Hosts::Workshop.for(host, repository)
    return puts("Seed demo_proofs: run demo_reviews first") unless workshop.tip("main")
    operations = Vintage::Agents::Operations.new(agent)
    expect = Vintage::Hosts::Local::EXPECT_FILE

    workshop.commit("agent/cap-delay", "Cap the retry delay at five seconds", {
      "src/http/retryPolicy.ts"      => CAPPED,
      "src/http/retryPolicy.test.ts" => CAPPED_TEST,
      expect                         => "expect src/http/retryPolicy.ts contains maxDelayMs\n",
    }, from: "main", author: "refactor-agent", at: 30.minutes.ago)
    operations.submit("acme/web", "agent/cap-delay", "Cap the retry delay at five seconds",
      "The pause between attempts stops doubling at the policy's `maxDelayMs`, five seconds by default.",
      "With twenty attempts the last pause was over a day long, so a job looked stuck.",
      proof: proof("src/http/retryPolicy.test.ts", expect))

    workshop.commit("agent/last-error", "Throw the last error once the attempts are spent", {
      "src/http/retryPolicy.test.ts" => LAST_ERROR_TEST,
      expect                         => "expect src/http/retryPolicy.ts contains throw lastError\n",
    }, from: "main", author: "refactor-agent", at: 20.minutes.ago)
    operations.submit("acme/web", "agent/last-error", "Throw the last error once the attempts are spent",
      "A caller of `withRetry` sees the error of the last attempt.",
      "A failed export was reported as a success.",
      proof: proof("src/http/retryPolicy.test.ts", expect))

    puts "Seed demo_proofs: #{Proof.where(repository_id: repository.id.not_nil!).count} proofs in acme/web"
  end

  private def self.proof(*tests : String) : Vintage::Proofs::Change
    Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration(Proof::FIX, tests.to_a))
  end
end

DemoProofs.run
