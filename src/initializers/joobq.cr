# JoobQ reads REDIS_URL (including its database and TLS) or REDIS_HOST/PORT/PASS.
require "joobq"
# Every job in src/jobs (`azu generate job SendEmail to:string` creates one there)
require "../jobs/**"

JoobQ.configure do |config|
  # Queue settings
  config.default_queue = "default"
  config.retries = 3
  config.expires = 1.day

  # Opt in with `azu jobs:worker --api` and management tokens.
  config.rest_api_enabled = false

  # Enable statistics tracking
  config.stats_enabled = true

  # A worker runs one job at a time, so that `workers` below is how many run at once. JoobQ's own answer is ten each:
  # forty revisions read together, in a container of 512 MB. It also takes the database away from the jobs that hold a
  # connection for their lock (a landing, a pull request) while they ask for a second one: ten of those
  # wait for each other until they fail.
  config.worker_batch_size = 1
end

# The queues a worker (src/worker.cr, `azu jobs:worker`) runs: register the job class, then name its queue and
# its number of workers. JoobQ.forge starts the queues listed in queue_configs.
# A queue runs one job class.
JoobQ::QueueFactory.register_job_type(Vintage::ProcessWebhookJob)
JoobQ.config.queue_configs["webhooks"] = {job_class_name: "Vintage::ProcessWebhookJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::SyncInstallationJob)
JoobQ.config.queue_configs["sync"] = {job_class_name: "Vintage::SyncInstallationJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::DeriveRevisionJob)
JoobQ.config.queue_configs["revisions"] = {job_class_name: "Vintage::DeriveRevisionJob", workers: 4, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::LandRepositoryJob)
JoobQ.config.queue_configs["landing"] = {job_class_name: "Vintage::LandRepositoryJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::CheckConflictsJob)
JoobQ.config.queue_configs["conflicts"] = {job_class_name: "Vintage::CheckConflictsJob", workers: 1, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::MirrorPullRequestJob)
JoobQ.config.queue_configs["pulls"] = {job_class_name: "Vintage::MirrorPullRequestJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::SyncPullRequestsJob)
JoobQ.config.queue_configs["pull-sync"] = {job_class_name: "Vintage::SyncPullRequestsJob", workers: 1, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::CheckInvariantsJob)
JoobQ.config.queue_configs["model-check"] = {job_class_name: "Vintage::CheckInvariantsJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::SuggestResolutionJob)
JoobQ.config.queue_configs["suggestions"] = {job_class_name: "Vintage::SuggestResolutionJob", workers: 2, throttle: nil}
JoobQ::QueueFactory.register_job_type(Vintage::NotifySlackJob)
JoobQ.config.queue_configs["notify"] = {job_class_name: "Vintage::NotifySlackJob", workers: 1, throttle: nil}

# Carries the request id into the job and its log lines (worker processes too).
Azu::Jobs.install

# Disable REST API for worker processes
if ARGV.includes?("--worker")
  JoobQ.config.rest_api_enabled = false
  Log.info { "JoobQ REST API disabled for worker process" }
end
