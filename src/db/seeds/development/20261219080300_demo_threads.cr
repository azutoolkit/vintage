# Seed: demo_threads (development)
# Load through azu db:seed so application configuration and schema are available.
#
# A few conversations on the demo organization's first review, so the review page shows threads under their
# lines, a thread that followed its line into a later revision, and a resolved one. Safe to run again.
require "../../../vintage"

module DemoThreads
  def self.person(login : String) : Vintage::Reviews::Author
    Vintage::Reviews::Author.new(Review::USER, login)
  end

  # The first added line of `path` in `revision` whose text contains `text` (any added line when none does).
  def self.line(revision : Revision, path : String, text : String) : Int32?
    file = RevisionFile.find_by(revision_id: revision.id.not_nil!, path: path) || return nil
    added = file.to_change.hunks.flat_map(&.lines).select(&.kind.add?)
    (added.find(&.text.includes?(text)) || added.first?).try(&.new_no)
  end

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_threads: run demo_organization first")
    review = Review.where(organization_id: organization.id.not_nil!).all.find(&.title.starts_with?("Pin JWT verification")) ||
             return puts("Seed demo_threads: run demo_reviews first")
    return puts("Seed demo_threads: already there") if ReviewThread.exists?(review_id: review.id.not_nil!)
    repository = Repository.find!(review.repository_id)
    revisions = Revision.where(review_id: review.id.not_nil!, state: Revision::READY).order(number: :asc).all
    first = revisions.first? || return puts("Seed demo_threads: the review has no revision that was read")
    latest = revisions.last
    open = Vintage::Threads::Open.new

    # Written on the first revision; it follows its line (or goes outdated) when the later one is read.
    if line = line(first, "src/auth/token_verifier.rs", "kid")
      thread = open.call(review, first, person("mchen"),
        "Does an unknown key id fail closed, or does it fall back to the current key?", "src/auth/token_verifier.rs", "new", line)
      open.reply(review, thread, person("priya"),
        "It fails closed: the lookup returns an error and verification stops there.\nThe new test covers a token signed with a key id we never issued.")
    end
    Vintage::Threads::Reanchor.new.run(review, latest, repository) unless latest.id == first.id

    if line = line(latest, "proto/session_v2.proto", "issued_at")
      open.call(review, latest, person("jonas"),
        "Field numbers are final once this ships. Is the gap before this one deliberate?", "proto/session_v2.proto", "new", line)
    end

    general = open.call(review, latest, person("dkim"), "Does the gateway need a matching change before this lands?")
    open.reply(review, general, person("priya"), "No. The gateway only forwards the token; it never looks inside.")
    Vintage::Threads.resolve(review, general, "dkim")

    puts "Seed demo_threads: #{ReviewThread.where(review_id: review.id.not_nil!).count} threads on #{review.label}"
  end
end

DemoThreads.run
