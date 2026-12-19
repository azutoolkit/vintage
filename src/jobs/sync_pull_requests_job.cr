require "azu/joobq"

module Vintage
  # Reads a repository's open pull requests from GitHub and adopts what Vintage has not seen
  # (`PullRequests::Adopt#catch_up`).
  struct SyncPullRequestsJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "pull-sync"
    @retries = 2
    @max_retries = 2

    getter repository_id : Int64

    def initialize(@repository_id : Int64)
    end

    def perform
      Repository.find?(repository_id).try { |repository| PullRequests::Adopt.new.catch_up(repository) }
    end
  end
end
