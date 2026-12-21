module Vintage
  # What the `vintage-server` binary can run as: the web server, the worker, or the database migrations.
  # `src/main.cr` chooses by its first argument; `src/server.cr` and `src/worker.cr` are the two a developer starts.
  module Processes
    COMMANDS = {
      "web"     => "serve HTTP (the default)",
      "worker"  => "run the background jobs and the landing queues",
      "migrate" => "apply the pending database migrations, then exit",
      "all"     => "migrate, then run web and worker together (one container)",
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
      registry = announce
      # JoobQ.forge ends the process itself once the queues have drained, so the worker takes itself off the list there.
      at_exit { registry.stop }
      # JoobQ.forge installs signal handlers, starts the queues, and drains jobs before exiting.
      JoobQ.forge
    end

    # Publishes this process as a JoobQ worker: a heartbeat every ten seconds that a console (JoobQUI) lists under
    # Workers, with the queues it serves. The same loop follows a worker count an operator sets there for a queue.
    # A process that dies without stopping drops off the list by itself after thirty seconds.
    def self.announce(registry : JoobQ::WorkerRegistry = JoobQ::WorkerRegistry.new) : JoobQ::WorkerRegistry
      registry.start
      registry
    end

    # The migration classes must be loaded by the caller (`require "./db/migrations/*"`). The schema file is a
    # development artefact (`azu db:migrate` writes it), so it is left alone here.
    def self.migrate : Nil
      migrator = VintageDB.migrator(CQL::MigratorConfig.new(auto_sync: false))
      pending = migrator.pending_migrations.size
      migrator.up
      Log.info { pending.zero? ? "The database is up to date." : "Applied #{pending} migrations." }
    end

    # For a host that gives one container one disk (the web process and the worker must share the mirrors):
    # applies the migrations, then runs `web` and `worker` as children of this process. Returns the exit status.
    def self.all(program : String = Process.executable_path || "./vintage-server") : Int32
      return 1 unless writable?(Git::Mirror.root)
      migrated = Process.run(program, ["migrate"], output: :inherit, error: :inherit)
      return 1 unless migrated.success?
      supervise([{program, ["worker"]}, {program, ["web"]}])
    end

    # Runs the commands side by side until one ends, then stops the others: a half-running Vintage looks alive
    # and does nothing, so the container ends and its host starts it again. A termination signal is passed on
    # to every child, and each gets the time to finish what it holds. 0 only after such a signal.
    def self.supervise(commands : Array({String, Array(String)})) : Int32
      children = commands.map { |(program, arguments)| Process.new(program, arguments, output: :inherit, error: :inherit) }
      asked = false
      ended = ::Channel(Process::Status).new(children.size)
      children.each { |child| spawn { ended.send child.wait } }
      Process.on_terminate do
        asked = true
        stop children
      end
      first = ended.receive
      Log.error { "A process ended (#{first.exit_code? || "signal"}); stopping the others." } unless asked
      stop children
      (children.size - 1).times { ended.receive }
      asked ? 0 : 1
    ensure
      Process.restore_interrupts!
    end

    # Whether the mirrors can be kept in `directory` (it is created when missing). A disk mounted for another
    # user would otherwise show only later, as repositories that never sync.
    def self.writable?(directory : String) : Bool
      Dir.mkdir_p(directory)
      probe = File.join(directory, ".vintage-write-#{Process.pid}")
      File.write(probe, "")
      File.delete(probe)
      true
    rescue ex : File::Error
      Log.error { "The mirror directory #{directory} cannot be written by this process (user id #{LibC.getuid}): #{ex.message}" }
      false
    end

    private def self.stop(children : Array(Process)) : Nil
      children.each do |child|
        child.terminate unless child.terminated?
      rescue RuntimeError
        # It ended in between.
      end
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
