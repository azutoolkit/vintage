module Vintage
  # What the `vintage-server` binary can run as: the web server, the worker, or the database migrations.
  # `src/main.cr` chooses by its first argument; `src/server.cr` and `src/worker.cr` are the two a developer starts.
  module Processes
    COMMANDS = {
      "web"     => "serve HTTP (the default)",
      "worker"  => "run the background jobs and the landing queues",
      "migrate" => "apply the pending database migrations, then exit",
      "version" => "print the version",
    }

    def self.web : Nil
      Vintage.start Vintage.handlers
    end

    def self.worker : Nil
      Log.info { "Starting JoobQ workers for queues: #{JoobQ.queues.keys.join(", ")}" }
      Log.info { "Default queue: #{JoobQ.config.default_queue}, retries: #{JoobQ.config.retries}" }
      sweep_landing_queues
      prune_notifications
      poll_github
      # The durable runs (azu/runs): the watches of agent tasks and the builds of proofs.
      runs = Azu::Runs.worker
      runs.start
      at_exit { runs.stop }
      # JoobQ.forge installs signal handlers, starts the queues, and drains jobs before exiting.
      JoobQ.forge
    end

    # The migration classes must be loaded by the caller (`require "./db/migrations/*"`). The schema file is a
    # development artefact (`azu db:migrate` writes it), so it is left alone here.
    def self.migrate : Nil
      migrator = VintageDB.migrator(CQL::MigratorConfig.new(auto_sync: false))
      pending = migrator.pending_migrations.size
      migrator.up
      Log.info { pending.zero? ? "The database is up to date." : "Applied #{pending} migrations." }
    end

    def self.usage : String
      String.build do |text|
        text << "Usage: vintage-server [command]\n\n"
        COMMANDS.each { |name, does| text << "  " << name.ljust(9) << does << '\n' }
      end
    end

    # Queues that are waiting (for checks, or after a missed trigger) are looked at now and then.
    # What a webhook would have told is asked for: often where GitHub cannot reach this Vintage, now and then
    # everywhere (`GitHub::Poll.interval`).
    private def self.poll_github : Nil
      spawn do
        loop do
          wait = GitHub::Poll.interval
          sleep wait || 1.minute
          next unless wait && GitHub::Credentials.current
          begin
            GitHub::Poll.run
          rescue ex
            Log.warn { "poll: the round failed (#{ex.message})" }
          end
        end
      end
    end

    # Notifications older than `Notify::KEPT` go, once a day. Several workers doing it at once is harmless.
    private def self.prune_notifications : Nil
      spawn do
        loop do
          begin
            Notify.prune
          rescue ex
            Log.warn { "Old notifications were not removed: #{ex.message}" }
          end
          sleep 1.day
        end
      end
    end

    private def self.sweep_landing_queues : Nil
      spawn do
        loop do
          sleep 20.seconds
          Landing::Orchestrator.sweep rescue nil
        end
      end
    end
  end
end
