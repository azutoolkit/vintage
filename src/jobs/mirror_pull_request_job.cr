require "azu/joobq"

module Vintage
  # Brings a review's GitHub pull request in step with the review (`PullRequests::Publish`).
  struct MirrorPullRequestJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "pulls"
    @retries = 4
    @max_retries = 4

    getter review_id : Int64

    def initialize(@review_id : Int64)
    end

    def perform
      PullRequests::Publish.new.run(review_id)
    end
  end
end
