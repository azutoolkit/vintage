require "azu/joobq"

module Vintage
  # Asks a model how it would resolve a review's conflicts (`Conflicts::Suggest`), once a person wants to know.
  struct SuggestResolutionJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "suggestions"
    @retries = 0
    @max_retries = 0

    getter suggestion_id : Int64

    def initialize(@suggestion_id : Int64)
    end

    def perform
      Conflicts::Suggest.run(suggestion_id)
    end
  end
end
