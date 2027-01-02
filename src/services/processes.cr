require "../join"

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
      prune_daily
      poll_github
      maintain_mirrors
      # The durable runs (azu/runs): the watches of agent tasks and the builds of proofs.
      follow_join
      runs = Azu::Runs.worker
      runs.start
      at_exit { runs.stop }
      registry = register_worker
      at_exit { registry.stop rescue nil } # without Redis the entry lapses by itself
      # JoobQ.forge installs signal handlers, starts the queues, and drains jobs before exiting.
      JoobQ.forge
    end

    # Lists this process on the Workers page of a JoobQUI console on the same Redis (a heartbeat every 10 seconds),
    # and follows the concurrency an operator sets for a queue there. `JoobQ.forge` of 0.9.0 does not start it.
    def self.register_worker : JoobQ::WorkerRegistry
      JoobQ::WorkerRegistry.new.tap(&.start)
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
      follow_join
      supervise([{program, ["worker"]}, {program, ["web"]}])
    end

    # Runs the commands side by side until one ends, then stops the others: a half-running Vintage looks alive
    # and does nothing, so the container ends and its host starts it again. A termination signal is passed on
    # to every child, and each gets the time to finish what it holds. 0 only after such a signal.
    def self.supervise(commands : Array({String, Array(String)})) : Int32
      children = commands.map { |(program, arguments)| Process.new(program, arguments, output: :inherit, error: :inherit) }
      @@children = children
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

    @@children = [] of Process

    # A process that joined a JoobQUI server (`Vintage::Join`) follows it: when that server changes what it gives,
    # or refuses the token, this process ends with status 1 and its host starts it again, to join afresh. `all`
    # ends by stopping its children (`supervise` then returns 1); a worker of its own exits, and the jobs it held
    # go back to their queues (JoobQ's recovery of a process that went away).
    def self.follow_join(join : Join? = Join.current) : Nil
      join.try &.follow(->(why : String) { join_ended(why) })
    end

    def self.join_ended(why : String) : Nil
      Log.error { "Stopping: #{why}. This process ends so that it starts again with what the server says now." }
      @@children.empty? ? exit(1) : stop(@@children)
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

    # Notifications older than `Notify::KEPT` and handled webhook deliveries older than `Webhooks::KEPT` go, once a day.
    # Several workers doing it at once is harmless.
    private def self.prune_daily : Nil
      spawn do
        loop do
          begin
            Notify.prune
          rescue ex
            Log.warn { "Old notifications were not removed: #{ex.message}" }
          end
          begin
            Webhooks.prune
          rescue ex
            Log.warn { "Old webhook deliveries were not removed: #{ex.message}" }
          end
          sleep 1.day
        end
      end
    end

    private def self.maintain_mirrors : Nil
      spawn do
        sleep Git::Maintenance::FIRST
        loop do
          begin
            Git::Maintenance.run
          rescue ex
            Log.warn { "The mirrors were not looked after: #{ex.message}" }
          end
          sleep Git::Maintenance::EVERY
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
