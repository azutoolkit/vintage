require "./vintage"

# The worker: the queues configured in src/initializers/joobq.cr and the landing queues.
# Start it with `azu jobs:worker` or `crystal run src/worker.cr`. A deployed Vintage runs `vintage-server worker`.
Vintage::Processes.worker
