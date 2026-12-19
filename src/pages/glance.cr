module Vintage
  # The small things a row of a list shows: who, as two letters, and when, as "5m".
  module Glance
    # Two letters for a person or an agent: "priya" is PR, "refactor-agent" is RA, "Dana Kim" is DK.
    def self.initials(name : String) : String
      words = name.split(/[^\p{L}\p{N}]+/, remove_empty: true)
      letters = words.size > 1 ? "#{words[0][0]}#{words[1][0]}" : (words.first? || "?")[0, 2]
      letters.upcase
    end

    # How long ago, short enough for a column: "now", "5m", "3h", "2d", "6w", then the date.
    def self.ago(time : Time?, now : Time = Azu::Clock.now) : String
      return "" unless time
      seconds = (now - time).total_seconds
      case
      when seconds < 60          then "now"
      when seconds < 3600        then "#{(seconds / 60).to_i}m"
      when seconds < 86_400      then "#{(seconds / 3600).to_i}h"
      when seconds < 14 * 86_400 then "#{(seconds / 86_400).to_i}d"
      when seconds < 70 * 86_400 then "#{(seconds / 604_800).to_i}w"
      else                            time.to_s(time.year == now.year ? "%-d %b" : "%b %Y")
      end
    end
  end
end
