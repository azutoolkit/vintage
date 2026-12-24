module Vintage
  module Webhooks
    # What a stored delivery means for Vintage. Anything that changes who or what an installation covers
    # triggers a fresh sync from GitHub: the payload says that something changed, GitHub says what is true now.
    class Process
      RESYNC = %w[installation_repositories repository member membership organization team]

      def initialize(@api : GitHub::Api = GitHub.api)
      end

      def run(delivery : WebhookDelivery) : Nil
        return unless delivery.state == WebhookDelivery::RECEIVED || delivery.state == WebhookDelivery::FAILED
        state = handle(delivery)
        finish(delivery, state)
      rescue ex
        finish(delivery, WebhookDelivery::FAILED, ex.message)
        raise ex # the job retries; the delivery stays visible as failed meanwhile
      end

      private def handle(delivery : WebhookDelivery) : String
        installation_id = delivery.installation_id
        case delivery.event
        when "installation"
          return WebhookDelivery::IGNORED unless installation_id
          installation(installation_id, delivery.action)
        when .in?(RESYNC)
          return WebhookDelivery::IGNORED unless installation_id
          Organizations::Sync.new(@api).run(installation_id)
          WebhookDelivery::PROCESSED
        when "push"
          push(delivery)
        when "check_run", "status"
          check(delivery)
        when "pull_request"
          pull_request(delivery)
        when "ping"
          WebhookDelivery::PROCESSED
        else
          WebhookDelivery::IGNORED
        end
      end

      private def installation(installation_id : Int64, action : String?) : String
        case action
        when "deleted"
          mark(installation_id, Organization::REMOVED)
        when "suspend"
          mark(installation_id, Organization::SUSPENDED)
        else
          Organizations::Sync.new(@api).run(installation_id)
        end
        WebhookDelivery::PROCESSED
      end

      # A push to a branch that open reviews follow gives each of them a new revision at the pushed commit.
      private def push(delivery : WebhookDelivery) : String
        payload = JSON.parse(delivery.payload)
        branch = payload["ref"]?.try(&.as_s?).try(&.lchop?("refs/heads/"))
        commit = payload["after"]?.try(&.as_s?)
        github_id = payload.dig?("repository", "id").try(&.as_i64?)
        return WebhookDelivery::IGNORED unless branch && commit && github_id && commit.matches?(Git::SHA)
        return WebhookDelivery::IGNORED if payload["deleted"]?.try(&.as_bool?) || commit.matches?(/\A0+\z/)
        repository = Repository.find_by(github_id: github_id, state: Repository::ACTIVE) || return WebhookDelivery::IGNORED

        # The default branch moved: whatever is being tested for landing was built on the old tip.
        Background.land(repository.id.not_nil!) if branch == repository.default_branch && repository.landing_enabled
        Background.check_conflicts(repository.id.not_nil!) if Conflicts::Detect.wanted?(repository, branch)

        pusher = payload.dig?("sender", "login").try(&.as_s?) || payload.dig?("pusher", "name").try(&.as_s?) || "github"
        author = Reviews::Author.new(Review::USER, pusher)
        revised = Review.where(repository_id: repository.id.not_nil!, source_ref: branch, status: Review::OPEN).all.count do |review|
          revise(review, author, commit)
        end
        revised > 0 ? WebhookDelivery::PROCESSED : WebhookDelivery::IGNORED
      end

      # A pull request was opened, pushed to, renamed, closed or merged on GitHub.
      private def pull_request(delivery : WebhookDelivery) : String
        payload = JSON.parse(delivery.payload)
        github_id = payload.dig?("repository", "id").try(&.as_i64?)
        repository = github_id.try { |id| Repository.find_by(github_id: id, state: Repository::ACTIVE) }
        data = payload["pull_request"]?
        return WebhookDelivery::IGNORED unless repository && data
        sender = payload.dig?("sender", "login").try(&.as_s?) || "someone on GitHub"
        changed = PullRequests::Adopt.new(@api).event(repository, delivery.action || "", GitHub::PullRequest.from_json(data), sender)
        changed ? WebhookDelivery::PROCESSED : WebhookDelivery::IGNORED
      end

      # A check run or a commit status: what CI says about one commit.
      private def check(delivery : WebhookDelivery) : String
        payload = JSON.parse(delivery.payload)
        github_id = payload.dig?("repository", "id").try(&.as_i64?)
        repository = github_id.try { |id| Repository.find_by(github_id: id, state: Repository::ACTIVE) }
        return WebhookDelivery::IGNORED unless repository

        if delivery.event == "status"
          sha = payload["sha"]?.try(&.as_s?)
          name = payload["context"]?.try(&.as_s?)
          state = {"success" => Check::PASSED, "pending" => Check::PENDING}.fetch(payload["state"]?.try(&.as_s?) || "", Check::FAILED)
          summary = payload["description"]?.try(&.as_s?)
        else
          run = payload["check_run"]?
          sha = run.try(&.["head_sha"]?).try(&.as_s?)
          name = run.try(&.["name"]?).try(&.as_s?)
          finished = run.try(&.["status"]?).try(&.as_s?) == "completed"
          conclusion = run.try(&.["conclusion"]?).try(&.as_s?) || ""
          state = finished ? (conclusion.in?("success", "neutral", "skipped") ? Check::PASSED : Check::FAILED) : Check::PENDING
          summary = finished && state == Check::FAILED ? "GitHub reported: #{conclusion}" : nil
        end
        return WebhookDelivery::IGNORED unless sha && name && sha.matches?(Git::SHA)

        Landing::Checks.record(repository, sha, name, state, summary)
        if finished = run.try { |found| GitHub::FinishedRun.from_json(found) }
          Insights::CheckRuns.keep(repository, sha, run.try(&.dig?("check_suite", "head_branch")).try(&.as_s?) || "", finished)
        end
        Landing::Health.noticed(repository, sha, name) if state == Check::FAILED
        Live.landing(repository)
        Background.land(repository.id.not_nil!) if LandingBatch.where(repository_id: repository.id.not_nil!, tip_sha: sha, state: LandingBatch::TESTING).exists?
        Proofs.step(repository) if Proofs.watched(repository).includes?(sha)
        Landing::Bisect.step(repository)
        WebhookDelivery::PROCESSED
      end

      private def revise(review : Review, author : Reviews::Author, commit : String) : Bool
        return false if Revision.where(review_id: review.id.not_nil!, requested_ref: commit).exists?
        return false if Revision.where(review_id: review.id.not_nil!, head_sha: commit).exists?
        Reviews::Submit.new.revise(review, author, commit)
        true
      rescue Reviews::Refused
        false
      end

      private def mark(installation_id : Int64, state : String) : Nil
        Organization.where(installation_id: installation_id).update_all(state: state, updated_at: Time.utc)
      end

      private def finish(delivery : WebhookDelivery, state : String, error : String? = nil) : Nil
        delivery.state = state
        delivery.error = error.try(&.[0, 500])
        delivery.processed_at = Time.utc
        delivery.save!
      end
    end
  end
end
