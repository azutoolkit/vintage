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
    rescue ex : Git::Error
      # The queue logs the message only; Git's own words say why.
      Log.warn { "landing: repository #{repository_id} could not be stepped (#{ex.logged})" }
      raise ex
    end
  end
end
