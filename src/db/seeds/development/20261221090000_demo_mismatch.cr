# Seed: demo_mismatch (development)
# Load through azu db:seed so application configuration and schema are available.
#
# A change of refactor-agent in acme/web that does more than it says: the title and intent speak of a typo, the
# diff changes what `greet` does, and one claim points at the callers, which are not in the diff. It shows the
# review page of a mismatch: the banner, the lines outside the diff, what to check, and the approval that asks
# to be acknowledged. Safe to run again.
require "../../../vintage"

module DemoMismatch
  TITLE = "Fix a typo in the greeting"

  GREETING = <<-TS
    // Greetings shown at the top of the dashboard.
    export function greet(name: string): string {
      return `Good day, ${capitalise(name)}.`;
    }

    export function farewell(name: string): string {
      return `See you soon, ${capitalise(name)}.`;
    }

    // The banner on a release day, and the hint under the search box.
    export function shout(name: string): string {
      return greet(name).toUpperCase();
    }

    export function whisper(name: string): string {
      return greet(name).toLowerCase();
    }

    function capitalise(name: string): string {
      return name.charAt(0).toUpperCase() + name.slice(1);
    }

    TS

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_mismatch: run demo_organization first")
    agent = Agent.find_by(organization_id: organization.id.not_nil!, name: "refactor-agent") || return puts("Seed demo_mismatch: run demo_agents first")
    repository = Repository.find_by(organization_id: organization.id.not_nil!, name: "web") || return
    return puts("Seed demo_mismatch: already there") if Review.exists?(repository_id: repository.id.not_nil!, title: TITLE)
    host = Vintage::Hosts::Local.new(Azu::Env.fetch(Vintage::Hosts::LOCAL, "data/local"))
    Vintage::Hosts.current = host
    Vintage::Background.inline = true
    workshop = Vintage::Hosts::Workshop.for(host, repository)
    return puts("Seed demo_mismatch: run demo_reviews first") unless workshop.tip("main")

    workshop.commit("main", "Dashboard: greetings", {"src/dashboard/greeting.ts" => GREETING}, author: "priya", at: 3.hours.ago)
    workshop.commit("agent/greeting-typo", TITLE, {
      "src/dashboard/greeting.ts" => GREETING.sub("${capitalise(name)}.`;\n}\n\nexport function farewell", "${capitalise(name.trim())}.`;\n}\n\nexport function farewell"),
    }, from: "main", author: "refactor-agent", at: 12.minutes.ago)
    author = Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id)
    opened = Vintage::Reviews::Submit.new.open(repository, author, TITLE, "agent/greeting-typo",
      intent: "Fixes a typo in the greeting.",
      why: "The greeting at the top of the dashboard read oddly for some names.",
      claims: Vintage::Reviews::Claims.parse(<<-CLAIMS))
        greet trims the name before capitalising it, so greet(" ada ") returns "Good day, Ada." src/dashboard/greeting.ts:3
        shout and whisper call greet, so they trim names too src/dashboard/greeting.ts:12
        No typo is fixed anywhere in this change
        CLAIMS
    at = 10.minutes.ago
    Review.where(id: opened.review.id.not_nil!).update_all(created_at: at, updated_at: at)
    Revision.where(id: opened.revision.id.not_nil!).update_all(created_at: at, updated_at: at)
    puts "Seed demo_mismatch: #{opened.review.label} in acme/web says less than it does"
  end
end

DemoMismatch.run
