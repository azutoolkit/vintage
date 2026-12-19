require "./vintage"

# JoobQ worker process: runs the queues configured in src/initializers/joobq.cr.
# Start it with `azu jobs:worker`, or `crystal run src/worker.cr -- --worker`.

Log.info { "Starting JoobQ workers for queues: #{JoobQ.queues.keys.join(", ")}" }
Log.info { "Default queue: #{JoobQ.config.default_queue}, retries: #{JoobQ.config.retries}" }

# Queues that are waiting (for checks, or after a missed trigger) are looked at now and then.
spawn do
  loop do
    sleep 20.seconds
    Vintage::Landing::Orchestrator.sweep rescue nil
  end
end

# JoobQ.forge installs signal handlers and drains jobs before exiting.

# Starts the queues and blocks
JoobQ.forge
