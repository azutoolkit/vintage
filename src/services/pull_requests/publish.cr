require "digest/sha256"

module Vintage
  module PullRequests
    # Writes a review to its GitHub pull request: opens one for a review that has none, keeps the status block
    # and the `vintage/review` commit status current, and closes it when the review lands or is closed.
    # It works out what the pull request should say and calls GitHub only when that changed.
    class Publish
      # The writer's lock of a review, and that of the one update that waits to write next.
      LOCK            = 7_142_000_000_000_i64
      WAITING         = 7_144_000_000_000_i64
      WAIT            = 20.seconds
      PAUSE           = 250.milliseconds
      DESCRIPTION_MAX = 140
      ERROR_MAX       = 300

      # Another process is writing this review's pull request and does not finish: try again later.
      class Busy < Exception
      end

      record Status, sha : String, state : String, description : String
      record Desired, title : String, lines : Array(String), open : Bool, status : Status?, farewell : String? do
        def digest : String
          Digest::SHA256.hexdigest({title, lines, open, status.try { |s| {s.sha, s.state, s.description} }, farewell}.to_s)
        end
      end

      def initialize(@api : GitHub::Api = GitHub.api, @host : Hosts::Host = Hosts.current,
                     @wait : Time::Span = WAIT)
      end

      # Writes when nobody else writes this review's pull request. Of the updates that come meanwhile one waits,
      # and the others leave their change to it: it reads the review only after it gave up its place.
      def run(review_id : Int64) : Nil
        AdvisoryLocks.connection do |connection|
          next unless turn?(connection, review_id)
          begin
            Review.find?(review_id).try { |review| step(review) }
          ensure
            Landing::Orchestrator.unlock(connection, LOCK + review_id)
          end
        end
      end

      # Takes the writer's lock, after the write under way if there is one. False when another update already waits.
      private def turn?(connection : ::DB::Connection, review_id : Int64) : Bool
        return true if lock?(connection, LOCK + review_id)
        return false unless lock?(connection, WAITING + review_id)
        begin
          started = Time.instant
          until lock?(connection, LOCK + review_id)
            raise Busy.new("The pull request of review #{review_id} is being written") if started.elapsed > @wait
            sleep PAUSE
          end
          true
        ensure
          Landing::Orchestrator.unlock(connection, WAITING + review_id)
        end
      end

      private def lock?(connection : ::DB::Connection, key : Int64) : Bool
        connection.query_one("SELECT pg_try_advisory_lock($1)", key, as: Bool)
      end

      private def step(review : Review) : Nil
        repository = Repository.find?(review.repository_id) || return
        return unless PullRequests.enabled?(repository)
        organization = Organization.find?(review.organization_id) || return
        token = @host.api_token(organization) || return
        had_error = !review.pull_error.nil?
        changed = sync(review, repository, organization, token)
        review.pull_error = nil
        save(review)
        Live.review(review, "pull") if changed || had_error
      rescue ex : GitHub::Error | Git::Error
        if review
          review.pull_error = (ex.message || "GitHub refused")[0, ERROR_MAX]
          save(review)
          Live.review(review, "pull")
        end
        raise ex
      end

      # True when the pull request was written to.
      private def sync(review : Review, repository : Repository, organization : Organization, token : String) : Bool
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        ready = revisions.reverse.find(&.ready?)
        want = desired(review, repository, organization, revisions, ready)

        if review.pull_number.nil?
          return false unless review.open? && review.origin == Review::VINTAGE
          branch = branch(review, repository, organization, ready) || return false
          pull = open(token, repository, review, branch, want)
          review.pull_number = pull.number
          review.pull_state = "open"
        else
          return false if want.digest == review.pull_digest
          update(token, repository, organization, review, want, ready)
        end
        want.status.try do |status|
          @api.set_status(token, repository.full_name, status.sha, status.state, status.description,
            PullRequests.review_url(organization, review), CONTEXT)
        end
        review.pull_digest = want.digest
        true
      end

      private def open(token : String, repository : Repository, review : Review, branch : String, want : Desired) : GitHub::PullRequest
        body = Body.merge(Body.prose(review, claims(review)), Body.block(want.lines))
        @api.create_pull(token, repository.full_name, want.title, branch, review.base_ref, body)
      rescue ex : GitHub::Error
        # GitHub keeps one open pull request per branch: someone opened it by hand, or an earlier try got through.
        raise ex unless ex.http_status == 422
        existing = @api.open_pulls(token, repository.full_name).find { |pull| pull.head_ref == branch && pull.base_ref == review.base_ref }
        raise ex unless existing
        @api.update_pull(token, repository.full_name, existing.number, body: Body.merge(existing.body, Body.block(want.lines)))
      end

      private def update(token : String, repository : Repository, organization : Organization, review : Review,
                         want : Desired, ready : Revision?) : Nil
        number = review.pull_number.not_nil!
        full_name = repository.full_name
        # A review that follows no branch has one of Vintage's own, moved to each new revision.
        if (branch = review.pull_branch) && ready && review.open?
          ready.head_sha.try { |sha| Git::Mirror.for(repository).publish(@host.remote(organization, repository), sha, branch) }
        end
        block = Body.block(want.lines)
        state = (want.open ? "open" : "closed") if (review.pull_state == "open") != want.open
        if !want.open && state
          want.farewell.try { |words| @api.comment(token, full_name, number, words) }
        end
        if review.origin == Review::GITHUB
          current = @api.pull(token, full_name, number)
          @api.update_pull(token, full_name, number, body: Body.merge(current.body, block), state: state)
        else
          @api.update_pull(token, full_name, number, title: want.title,
            body: Body.merge(Body.prose(review, claims(review)), block), state: state)
        end
        review.pull_state = want.open ? "open" : "closed"
        if !want.open && (branch = review.pull_branch)
          Git::Mirror.for(repository).unpublish(@host.remote(organization, repository), branch)
        end
      end

      # The branch the pull request comes from: the review's own, or one Vintage pushes for a bare commit.
      private def branch(review : Review, repository : Repository, organization : Organization, ready : Revision?) : String?
        review.source_ref || begin
          sha = ready.try(&.head_sha) || return nil
          branch = "vintage/review/#{review.number}"
          Git::Mirror.for(repository).publish(@host.remote(organization, repository), sha, branch)
          review.pull_branch = branch
          branch
        end
      end

      private def desired(review : Review, repository : Repository, organization : Organization,
                          revisions : Array(Revision), ready : Revision?) : Desired
        url = PullRequests.review_url(organization, review)
        head = String.build do |text|
          text << "**[" << review.label << " in Vintage](" << url << ")**"
          # The revision the lines below are about: a later one that could not be read is not what is judged.
          (revisions.reverse.find { |revision| !revision.failed? } || revisions.last?).try { |revision| text << " · " << revision.label }
          ready.try { |revision| revision.risk.try { |risk| text << " · " << Semantic::Risk.from(risk).label << " risk" } }
        end
        lines = [head]
        status = nil
        farewell = nil

        case review.status
        when Review::LANDED
          landed = LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LANDED).order(id: :desc).first?.try(&.landed_sha)
          words = landed ? "Landed on `#{repository.default_branch}` as `#{landed[0, 7]}` through Vintage." : "Merged on GitHub."
          lines << words
          farewell = "#{words} Vintage lands a change as one new commit, so GitHub shows this pull request as closed, not merged." if landed
          if landed && (sha = ready.try(&.head_sha))
            status = Status.new(sha, "success", "Landed on #{repository.default_branch} as #{landed[0, 7]}")
          end
        when Review::CLOSED
          words = "The review was closed#{review.closed_by.try { |by| " by `#{by}`" }}."
          lines << words
          farewell = words
        else
          target = Reviews::Standing.target(revisions)
          standing = target.try { |revision| Reviews::Standing.of(organization, revision) }
          if target && standing
            if standing.satisfied?
              lines << "Approved in Vintage."
              description = "Approved in Vintage"
            else
              open = standing.open.map(&.sentence)
              standing.proof_line.try { |line| open << line.sentence unless line.met? }
              open.each { |sentence| lines << "- #{Body.quiet(sentence)}" }
              description = open.join(" ")
            end
            proof(target, standing).try { |words| lines << words }
            target.head_sha.try do |sha|
              status = Status.new(sha, standing.satisfied? ? "success" : "pending", description[0, DESCRIPTION_MAX])
            end
            stopped(review, target).try { |why| lines << "A landing was tried and did not go through. #{Body.quiet(why)}" }
          else
            lines << "Vintage is reading the latest revision."
          end
        end
        lines << "<sub>The review, its threads and its approvals are in Vintage; this pull request mirrors them.</sub>"
        Desired.new(review.title, lines, review.open?, status, farewell)
      end

      # Where the revision's proof stands, unless the list of what is missing already says it.
      private def proof(revision : Revision, standing : Policy::Status) : String?
        return if standing.proof_line.try { |line| !line.met? }
        proof = Proofs.of(revision) || return
        case proof.state
        when Proof::PROVED                   then "**Proof:** proved. #{proof.reason}"
        when Proof::UNPROVED                 then "**Proof:** not proved. #{Body.quiet(proof.reason || "")}".strip
        when Proof::BUILDING, Proof::TESTING then "**Proof:** being proved."
        end
      end

      # Why the last try to land `revision` stopped; nil when none was made, or it is under way. A new
      # revision starts clean.
      private def stopped(review : Review, revision : Revision) : String?
        entry = LandingEntry.where(review_id: review.id.not_nil!, revision_id: revision.id.not_nil!).order(id: :desc).first?
        entry.failure if entry && entry.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT)
      end

      private def claims(review : Review) : Array(Claim)
        Claim.where(review_id: review.id.not_nil!).order(position: :asc).all
      end

      private def save(review : Review) : Nil
        Review.where(id: review.id.not_nil!).update_all(pull_number: review.pull_number, pull_state: review.pull_state,
          pull_branch: review.pull_branch, pull_digest: review.pull_digest, pull_error: review.pull_error)
      end
    end
  end
end
