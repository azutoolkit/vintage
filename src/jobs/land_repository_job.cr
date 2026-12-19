require "azu/joobq"

module Vintage
  # One look at a repository's landing queue (`Landing::Orchestrator`). Running it again is safe.
  struct LandRepositoryJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "landing"
    @retries = 3
    @max_retries = 3

    getter repository_id : Int64

    def initialize(@repository_id : Int64)
    end

    def perform
      Landing::Orchestrator.run(repository_id)
    end
  end
end
