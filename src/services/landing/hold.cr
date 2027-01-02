module Vintage
  module Landing
    # The switch that holds every landing queue of this Vintage at once (the feature flag `landing`), for the one who runs it. Reviews
    # are still queued while it is off; nothing is tested and no default branch moves. An owner's switch is `landing_enabled`.
    module Hold
      SENTENCE = "Landing is on hold for this whole Vintage: the queues stand still until its operator lets them go on."

      def self.on? : Bool
        !Azu::Features.active?(:landing)
      end
    end
  end
end
