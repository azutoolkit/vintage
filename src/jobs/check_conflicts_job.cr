require "azu/joobq"

module Vintage
  # Sees which open reviews of a repository still merge after one of its branches moved (`Conflicts::Detect`).
  struct CheckConflictsJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "conflicts"
    @retries = 3
    @max_retries = 3

    getter repository_id : Int64

    def initialize(@repository_id : Int64)
    end

    def perform
      Conflicts::Detect.run(repository_id)
    rescue ex : Git::Error
      Log.warn { "conflicts: repository #{repository_id} could not be checked (#{ex.logged})" }
      raise ex
    end
  end
end
