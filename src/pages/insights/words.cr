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
        Landing::Failure::ALREADY   => "Already on the default branch",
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

      # "Dec 3", never a year: no period is that long.
      def self.day(time : Time) : String
        time.to_s("%b %-d")
      end

      def self.share(share : Int32?) : String
        share ? "#{share}%" : "–"
      end

      # How a share moved since the period before, in points; nil when that period has nothing to compare with.
      def self.points(now : Int32?, before : Int32?, up : String, down : String, days : Int32) : String?
        return unless now && before
        return "Same as the #{days} days before" if now == before
        moved = (now - before).abs
        "#{moved} #{moved == 1 ? "point" : "points"} #{now > before ? up : down} than the #{days} days before"
      end

      # How a time moved since the period before; less than a minute is no difference.
      def self.faster(now : Time::Span?, before : Time::Span?, days : Int32) : String?
        return unless now && before
        moved = (now - before).abs
        return "Same as the #{days} days before" if moved < 1.minute
        "#{span(moved)} #{now < before ? "faster" : "slower"} than the #{days} days before"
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
