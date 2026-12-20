module LandingSim
  # The rules of AGENTS.md that landing must keep, whatever the order of events.
  module Rules
    @@batches = ""
    @@step = -1
    @@fingerprint = ""
    @@changed = true

    BATCHES = "SELECT concat_ws(',', count(*), max(updated_at)) FROM landing_batches"

    # What the rules read, summed up in one query. Most steps of a universe touch none of it, and reading
    # the tables in full after every step would cost a universe a minute.
    FINGERPRINT = <<-SQL
      SELECT concat_ws(',',
        (SELECT count(*) FROM landing_batches WHERE state = 'testing'), (SELECT max(updated_at) FROM landing_batches),
        (SELECT max(updated_at) FROM landings), (SELECT max(updated_at) FROM reviews),
        (SELECT count(*) FROM revisions), (SELECT count(*) FROM approvals))
      SQL

    def self.reset : Nil
      @@batches = ""
      @@step = -1
      @@fingerprint = ""
      @@changed = true
    end

    # Whether anything a rule reads changed since the rules last looked: asked once per step.
    private def self.changed? : Bool
      step = Azu::Sim.world.trace.size
      return @@changed if step == @@step
      @@step = step
      now = VintageDB.exec_query { |connection| connection.query_one(FINGERPRINT, as: String) }
      @@changed = now != @@fingerprint
      @@fingerprint = now
      @@changed
    end

    # One step at a time per repository: that is what the advisory lock is for.
    def self.one_batch_under_test : String?
      return nil unless changed?
      count = LandingBatch.where(state: LandingBatch::TESTING).count
      "#{count} batches are under test at once" if count > 1
    end

    def self.landed_reviews_have_landed : String?
      return nil unless changed?
      Review.where(status: Review::LANDED).all.each do |review|
        entry = LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LANDED).first?
        return "#{review.label} is landed, but none of its landing entries is" unless entry
        return "#{review.label} is landed without a landed commit" unless entry.landed_sha
      end
      nil
    end

    # An approval belongs to one revision: what lands is the review's latest revision, approved as it is.
    def self.lands_the_approved_latest_revision : String?
      return nil unless changed?
      LandingEntry.where(state: LandingEntry::LANDED).all.each do |entry|
        review = Review.find!(entry.review_id)
        latest = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!
        landed = Revision.find!(entry.revision_id)
        return "#{review.label} landed #{landed.label}, but its latest revision is #{latest.label}" unless latest.id == landed.id
        approvals = Approval.where(revision_id: landed.id.not_nil!).all.reject { |approval| approval.user_id == review.author_user_id }
        return "#{review.label} landed #{landed.label}, which nobody but its author approved" if approvals.empty?
      end
      nil
    end

    # The default branch moves only to a commit whose checks passed. A commit counts by the batch that
    # tested it, not by the landing entries: between the push and the rows that record it, main is already
    # ahead of them. Read from Git, so only when a batch changed or someone pushed by hand since the last look.
    def self.main_only_moves_to_tested_commits : String?
      return nil unless LandingSim.workshop? # still in setup
      key = "#{VintageDB.exec_query { |connection| connection.query_one(BATCHES, as: String) }},#{LandingSim.outside.size}"
      return nil if key == @@batches
      @@batches = key

      tested = {} of String => LandingBatch
      LandingBatch.all.each do |batch|
        tested[batch.tip_sha] = batch
        LandingEntry.where(batch_id: batch.id.not_nil!).all.each { |entry| entry.merge_sha.try { |sha| tested[sha] = batch } }
      end
      git("rev-list", "--first-parent", "#{LandingSim.start}..refs/heads/main").each_line(chomp: true) do |sha|
        next if LandingSim.outside.includes?(sha)
        batch = tested[sha]? || return "main has #{sha[0, 7]}, which no landing batch tested"
        # A batch still under test may already have been pushed: the rows that say so come next.
        return "#{sha[0, 7]} reached main from a batch that is #{batch.state}" unless batch.state.in?(LandingBatch::LANDED, LandingBatch::TESTING)
        checks = Vintage::Landing::Checks.of(LandingSim.repository, batch.tip_sha)
        verdict = Vintage::Landing::Checks.verdict(LandingSim.repository.required_check_names, checks)
        return "#{sha[0, 7]} reached main, but the checks of the tested commit #{batch.tip_sha[0, 7]} say #{verdict}" unless verdict.passed?
      end
      nil
    end

    def self.nothing_live? : Bool
      !LandingEntry.where(state: LandingEntry::LIVE).exists?
    end

    # Git read in place, without the fibers `Git::Command` starts: this runs inside the simulator itself.
    private def self.git(*args : String) : String
      Process.run("git", ["-C", LandingSim.workshop.path, *args], env: {"GIT_CONFIG_GLOBAL" => "/dev/null"}) do |process|
        process.output.gets_to_end
      end
    end
  end
end
