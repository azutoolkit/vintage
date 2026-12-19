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

    def self.derive_revision(revision_id : Int64) : Nil
      if inline?
        DeriveRevisionJob.new(revision_id).perform
      else
        DeriveRevisionJob.enqueue(revision_id: revision_id)
      end
    end
  end
end
