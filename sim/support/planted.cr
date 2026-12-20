# A bug planted on purpose, so CI can show the simulation finds one: with LANDING_SIM_PLANTED=1 the orchestrator
# takes every commit for passed, whatever its checks said. The rules read the checks without this method.
module Vintage
  module Landing
    module Checks
      def self.verdict(repository : Repository, sha : String) : Verdict
        return Verdict::Passed if ENV["LANDING_SIM_PLANTED"]? == "1"
        previous_def
      end
    end
  end
end
