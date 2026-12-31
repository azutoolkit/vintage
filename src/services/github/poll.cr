require "socket"

module Vintage
  module GitHub
    # Asks GitHub for what a webhook would have told: new commits on branches under review, what CI says about
    # commits being tested for landing, and pull requests opened, pushed to or closed. The worker runs it often
    # where GitHub cannot reach this Vintage (a computer behind `localhost`), and now and then everywhere, so a
    # missed delivery is caught up. Everything it does is safe to repeat.
    class Poll
      LOCK     = 7_143_000_000_000_i64
      WITHOUT  = 30.seconds
      WITH     = 10.minutes
      RECENT   = 2.hours
      INTERVAL = "GITHUB_POLL_SECONDS"

      # How long the worker waits between two rounds, or nil when polling is turned off (`GITHUB_POLL_SECONDS=0`).
      def self.interval : Time::Span?
        if seconds = ENV[INTERVAL]?.try(&.strip.to_i?)
          return seconds <= 0 ? nil : {seconds, 10}.max.seconds
        end
        Manifest.reachable? ? WITH : WITHOUT
      end

      # One round over every repository with something in flight, in one process at a time.
      # Returns how many repositories had news.
      def self.run(api : Api = GitHub.api, host : Hosts::Host = Hosts.current) : Int32
        AdvisoryLocks.connection do |connection|
          return 0 unless connection.query_one("SELECT pg_try_advisory_lock($1)", LOCK, as: Bool)
          begin
            poll = new(api, host)
            repositories.count do |repository|
              poll.repository(repository)
            rescue ex : GitHub::Error | Git::Error | IO::Error | Socket::Error
              Log.warn { "poll: #{repository.full_name} could not be asked about (#{ex.message})" }
              false
            end
          ensure
            connection.exec("SELECT pg_advisory_unlock($1)", LOCK)
          end
        end
      end

      # Repositories with an open review, a change in the landing queue, or pull requests to adopt.
      def self.repositories : Array(::Repository)
        ids = Review.where(status: Review::OPEN).all.map(&.repository_id).to_set
        LandingEntry.where(state: LandingEntry::LIVE).all.each { |entry| ids << entry.repository_id }
        ::Repository.where(state: ::Repository::ACTIVE).all.select do |repository|
          !repository.archived && (ids.includes?(repository.id.not_nil!) || repository.pull_requests)
        end
      end

      def initialize(@api : Api = GitHub.api, @host : Hosts::Host = Hosts.current)
      end

      # True when GitHub had something Vintage did not know yet.
      def repository(repository : ::Repository) : Bool
        organization = Organization.find?(repository.organization_id) || return false
        return false unless organization.state == Organization::ACTIVE
        token = @host.api_token(organization) || return false

        Git::Mirror.for(repository).fetch(@host.remote(organization, repository))
        news = commits(repository)
        news = true if checks(repository, token)
        news = true if PullRequests::Adopt.new(@api, @host).catch_up(repository) > 0
        Conflicts::Detect.new(repository).all
        news
      end

      # A branch an open review follows moved: the review gets a revision at its new tip.
      private def commits(repository : ::Repository) : Bool
        mirror = Git::Mirror.for(repository)
        revised = Review.where(repository_id: repository.id.not_nil!, status: Review::OPEN).all.count do |review|
          branch = review.source_ref
          tip = branch.try { |name| mirror.branch(name) }
          tip ? revise(review, tip) : false
        end
        revised > 0
      end

      private def revise(review : Review, commit : String) : Bool
        id = review.id.not_nil!
        return false if Revision.where(review_id: id, requested_ref: commit).exists?
        return false if Revision.where(review_id: id, head_sha: commit).exists?
        return false if Revision.where(review_id: id, state: Revision::PENDING).exists?
        Reviews::Submit.new.revise(review, Reviews::Author.new(Review::USER, "github"), commit)
        true
      rescue Reviews::Refused
        false
      end

      # What CI says about the commits being tested for landing, and about the commit that landed last.
      private def checks(repository : ::Repository, token : String) : Bool
        proving = Proofs.watched(repository)
        return false unless repository.landing_enabled || !proving.empty?
        id = repository.id.not_nil!
        testing = LandingBatch.where(repository_id: id, state: LandingBatch::TESTING).all
        # The branch CI ran on, for the commits whose runs count on the Insights page: a proof's or a bisect's do not.
        branches = testing.to_h { |batch| {batch.tip_sha, batch.ref} }
        landed = LandingEntry.where(repository_id: id, state: LandingEntry::LANDED).order(id: :desc).first?
        bisecting = Landing::Bisect.watched(repository)
        watched = branches.keys + proving + bisecting
        if landed && (sha = landed.landed_sha) && landed.updated_at.try { |at| at > Time.utc - RECENT }
          watched << sha
          branches[sha] ||= repository.default_branch
        end

        changed = false
        step = false
        watched.uniq.each do |sha|
          known = Landing::Checks.of(repository, sha).to_h { |check| {check.name, check.state} }
          @api.commit_checks(token, repository.full_name, sha).each do |check|
            if (run = check.run) && (branch = branches[sha]?)
              Insights::CheckRuns.keep(repository, sha, branch, run)
            end
            next if check.name == PullRequests::CONTEXT || known[check.name]? == check.state
            Landing::Checks.record(repository, sha, check.name, check.state, check.summary)
            Landing::Health.noticed(repository, sha, check.name) if check.state == Check::FAILED
            changed = true
            step = true if testing.any? { |batch| batch.tip_sha == sha }
          end
        end
        Live.landing(repository) if changed
        Background.land(id) if step
        # Also when nothing changed: a proof CI never answers ends when its time is up.
        Proofs.step(repository, @host) unless proving.empty?
        Landing::Bisect.step(repository, @host)
        changed
      end
    end
  end
end
