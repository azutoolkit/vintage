# Seed: demo_landing (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Turns landing on for the demo organization's docs repository and takes four reviews through it, so the
# landing pages show every state: two that landed, one whose checks failed and went back to the agent that
# wrote it, and one under test. The demo repository has no CI, so the checks are written here by hand; the
# last one is left running and times out after an hour, as a real check that never reports would.
# Safe to run again.
require "../../../vintage"

module DemoLanding
  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_landing: run demo_organization first")
    repository = Repository.find_by(organization_id: organization.id.not_nil!, name: "docs") || return
    return puts("Seed demo_landing: already there") if repository.landing_enabled
    root = Azu::Env.fetch(Vintage::Hosts::LOCAL, "data/local")
    quiet = Vintage::Hosts::Local.new(root, ci: false)
    Vintage::Hosts.current = quiet
    Vintage::Background.inline = true
    workshop = Vintage::Hosts::Workshop.for(quiet, repository)
    return puts("Seed demo_landing: run demo_reviews first") unless workshop.tip("main")
    repository.landing_enabled = true
    repository.save!

    # 1. Opened by an agent, approved, tested, and stopped by a failing check.
    if agent = Agent.find_by(organization_id: organization.id.not_nil!, name: "docs-agent")
      workshop.commit("agent/api-reference", "Regenerate the API reference", {
        "reference/api.md" => "# API reference\n\n## POST /v1/jobs\n\nQueues a job. See [retries](../guides/retries.md).\n\n## GET /v1/jobs/:id\n\nReads one job.\n",
      }, from: "main", author: "docs-agent", at: 3.hours.ago)
      Vintage::Agents::Operations.new(agent).submit("acme/docs", "agent/api-reference", "Regenerate the API reference",
        "The API reference lists the two job endpoints.", "The reference was last written by hand two releases ago.")
      if review = Review.find_by(organization_id: organization.id.not_nil!, title: "Regenerate the API reference")
        approve(organization, review, "mchen")
        Vintage::Landing::Queue.request(organization, review, repository, "@mchen")
        report(repository, review, {"build" => Check::PASSED, "links" => Check::FAILED}, "1 dead link: ../guides/retries.md")
      end
    end

    # 2 and 3. Two small changes that land, one after the other.
    Vintage::Hosts.current = Vintage::Hosts::Local.new(root)
    land(organization, repository, workshop, "priya", "mchen", "troubleshooting", "Add a troubleshooting page",
      {"guides/troubleshooting.md" => "# Troubleshooting\n\n## The worker does not start\n\nCheck that Redis is reachable from the worker's network.\n"},
      "A troubleshooting page with the question support hears most.", "Support answered it four times last week.")
    land(organization, repository, workshop, "mchen", "priya", "staging", "Document the staging environment",
      {"guides/staging.md" => "# Staging\n\nStaging is rebuilt from main every night at 02:00 UTC. Data there is not kept.\n"},
      "Where staging comes from and how long its data lives.", "New joiners ask on their first day.")

    # 4. One more, left under test.
    Vintage::Hosts.current = quiet
    if review = open(repository, workshop, "jonas", "rotate", "Explain how to rotate credentials",
         {"guides/credentials.md" => "# Rotating credentials\n\n1. Create the new key.\n2. Deploy with both keys accepted.\n3. Remove the old key a day later.\n"},
         "The three steps of a key rotation.", "The last rotation was done from memory.")
      approve(organization, review, "priya")
      Vintage::Landing::Queue.request(organization, review, repository, "@priya")
      report(repository, review, {"build" => Check::PASSED, "links" => Check::PENDING})
    end
    Vintage::Hosts.current = Vintage::Hosts::Local.new(root)
    puts "Seed demo_landing: landing is on for acme/docs"
  end

  private def self.land(organization, repository, workshop, author, approver, branch, title, files, intent, why) : Nil
    review = open(repository, workshop, author, branch, title, files, intent, why) || return
    approve(organization, review, approver)
    Vintage::Landing::Queue.request(organization, review, repository, "@#{approver}")
  end

  private def self.open(repository, workshop, author, branch, title, files, intent, why) : Review?
    return if Review.exists?(organization_id: repository.organization_id, title: title)
    workshop.commit(branch, title, files, from: "main", author: author)
    Vintage::Reviews::Submit.new.open(repository, Vintage::Reviews::Author.new(Review::USER, author), title, branch,
      intent: intent, why: why).review
  end

  private def self.approve(organization : Organization, review : Review, login : String) : Nil
    member = Membership.find_by(organization_id: organization.id.not_nil!, login: login) || return
    revision = Vintage::Landing::Queue.target(review) || return
    Approval.new(review.id.not_nil!, revision.id.not_nil!, member.github_user_id, login).save!
  end

  # What CI would have said about the commit the review is tested as.
  private def self.report(repository : Repository, review : Review, checks : Hash(String, String), summary : String? = nil) : Nil
    entry = LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::TESTING).first || return
    sha = entry.merge_sha || return
    checks.each { |name, state| Vintage::Landing::Checks.record(repository, sha, name, state, state == Check::FAILED ? summary : nil) }
    Vintage::Background.land(repository.id.not_nil!)
  end
end

DemoLanding.run
