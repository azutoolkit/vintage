module Vintage
  module Insights
    # How the Insights page says durations and reasons.
    module Words
      REASONS = {
        Landing::Failure::CONFLICT  => "Conflict with the default branch",
        Landing::Failure::CHECKS    => "Checks failed",
        Landing::Failure::NO_CHECKS => "No check reported",
        Landing::Failure::SLOW      => "Checks did not finish in time",
        Landing::Failure::PUSH      => "The default branch could not be moved",
        Landing::Failure::REFUSED   => "The commit to test was refused",
        Landing::Failure::OTHER     => "Something else",
      }

      ANYONE = "Anyone with write access"

      # "under a minute", "12 min", "5 h", "3 d": rounded, never more precise than it is worth.
      def self.span(span : Time::Span?) : String
        return "–" unless span
        minutes = span.total_minutes
        case
        when minutes < 1     then "under a minute"
        when minutes < 60    then "#{minutes.round.to_i} min"
        when minutes < 2_880 then "#{(minutes / 60).round.to_i} h"
        else                      "#{(minutes / 1_440).round.to_i} d"
        end
      end

      def self.reason(kind : String) : String
        REASONS[kind]? || REASONS[Landing::Failure::OTHER]
      end

      def self.team(team : String?) : String
        team ? "@#{team}" : ANYONE
      end
    end
  end
end
