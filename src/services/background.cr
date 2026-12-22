module Vintage
  # Where background work is handed over. A web process enqueues on JoobQ (Redis); the specs run the
  # job in place, so they need no worker.
  module Background
    class_property? inline : Bool = false

    def self.sync_installation(installation_id : Int64) : Nil
      if inline?
        SyncInstallationJob.new(installation_id).perform
      else
        SyncInstallationJob.enqueue(installation_id: installation_id)
      end
    end

    def self.process_webhook(delivery_id : Int64) : Nil
      if inline?
        ProcessWebhookJob.new(delivery_id).perform
      else
        ProcessWebhookJob.enqueue(delivery_id: delivery_id)
      end
    end

    # Looks at a repository's landing queue: settles the batch under test and starts the next.
    def self.land(repository_id : Int64) : Nil
      if inline?
        Landing::Orchestrator.run(repository_id)
      else
        LandRepositoryJob.enqueue(repository_id: repository_id)
      end
    end

    # A branch of the repository moved: sees which open reviews still merge.
    def self.check_conflicts(repository_id : Int64) : Nil
      if inline?
        Conflicts::Detect.run(repository_id)
      else
        CheckConflictsJob.enqueue(repository_id: repository_id)
      end
    end

    # Asks a model how it would resolve a review's conflicts.
    def self.suggest_resolution(suggestion_id : Int64) : Nil
      if inline?
        Conflicts::Suggest.run(suggestion_id)
      else
        SuggestResolutionJob.enqueue(suggestion_id: suggestion_id)
      end
    end

    # Brings a review's GitHub pull request in step with the review.
    def self.mirror_pull(review_id : Int64) : Nil
      if inline?
        begin
          PullRequests::Publish.new.run(review_id)
        rescue ex : GitHub::Error | Git::Error | PullRequests::Publish::Busy
          Log.warn { "The pull request of review #{review_id} was not written: #{ex.message}" }
        end
      else
        MirrorPullRequestJob.enqueue(review_id: review_id)
      end
    end

    # Reads a repository's open pull requests from GitHub and adopts what Vintage has not seen.
    def self.sync_pulls(repository_id : Int64) : Nil
      if inline?
        begin
          Repository.find?(repository_id).try { |repository| PullRequests::Adopt.new.catch_up(repository) }
        rescue ex : GitHub::Error
          Log.warn { "The pull requests of repository #{repository_id} were not read: #{ex.message}" }
        end
      else
        SyncPullRequestsJob.enqueue(repository_id: repository_id)
      end
    end

    # Posts one stored event to the organization's Slack channel.
    def self.notify_slack(notification_id : Int64) : Nil
      if inline?
        begin
          Notify::Slack.deliver(notification_id)
        rescue ex : Notify::Slack::Failed
          Log.warn { "Notification #{notification_id} was not posted to Slack: #{ex.message}" }
        end
      else
        NotifySlackJob.enqueue(notification_id: notification_id)
      end
    end

    # Builds the commits a revision is proved on.
    def self.prove(proof_id : Int64) : Nil
      if inline?
        Proofs::Build.new.run(proof_id)
      else
        Proofs::Run.start(proof_id)
      end
    end

    # Watches a task an agent picked up (`Agents::Quiet`). The specs have no worker, so nothing watches there:
    # they call `Quiet.check` themselves. `watched` records the tasks asked for.
    class_getter watched = [] of Int64

    def self.watch_task(task : AgentTask) : Nil
      if inline?
        @@watched << task.id.not_nil!
      else
        begin
          Agents::Watch.start(task)
        rescue ex : IO::Error | ::Redis::Error
          Log.warn { "Task #{task.id} is not watched: #{ex.message}" }
        end
      end
    end

    # Has a model read a revision against the repository's invariants.
    def self.model_check(revision_id : Int64) : Nil
      if inline?
        Invariants::Check.new.run(revision_id)
      else
        CheckInvariantsJob.enqueue(revision_id: revision_id)
      end
    end

    def self.derive_revision(revision_id : Int64) : Nil
      if inline?
        DeriveRevisionJob.new(revision_id).perform
      else
        DeriveRevisionJob.enqueue(revision_id: revision_id)
      end
    end
  end
end
