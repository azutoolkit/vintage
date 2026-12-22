module Vintage
  module Conflicts
    # Answers that follow from the texts alone. A rule only fills in the form, with its reason beside it: nothing is
    # decided until a person sends it.
    module Rules
      record Suggestion, choice : String, reason : String

      # Files in which moving a line sideways, or splitting it, changes what it means.
      INDENTED = /(\.(pyi?|ya?ml|mk|haml|slim|pug|jade|sass|styl|coffee|nim|fsx?|hs|elm|md|rst)|(\A|\/)(GNU)?[Mm]akefile[^\/]*)\z/i

      def self.for(path : String, region : Region, target : String) : Suggestion?
        main, change, before = region.main, region.change, region.before
        unless path.matches?(INDENTED)
          return Suggestion.new(Answer::MAIN, "both sides differ only in whitespace") if same?(main, change)
          return Suggestion.new(Answer::CHANGE, "#{target} changed only whitespace here") if same?(main, before)
          return Suggestion.new(Answer::MAIN, "this change changed only whitespace here") if same?(change, before)
        end
        return Suggestion.new(Answer::MAIN, "#{target} already has these lines of this change, and more") if holds?(region, main, change)
        Suggestion.new(Answer::CHANGE, "this change already has these lines of #{target}, and more") if holds?(region, change, main)
      end

      private def self.same?(one : String, other : String) : Bool
        !one.blank? && one.split == other.split
      end

      # `outer` has every line of `inner`, together and in order, and `inner` did more than take lines away.
      private def self.holds?(region : Region, outer : String, inner : String) : Bool
        return false if inner.blank? || region.added(inner).empty?
        wide, narrow = Region.lines(outer), Region.lines(inner)
        return false if narrow.size >= wide.size || narrow.size.to_i64 * wide.size > 250_000
        (0..wide.size - narrow.size).any? { |at| wide[at, narrow.size] == narrow }
      end
    end
  end
end
