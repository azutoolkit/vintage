module Vintage
  module Conflicts
    # What a person decided about one region. Only `EDIT` carries lines, those the person wrote; for the others the
    # lines are taken from Git again whenever they are needed.
    struct Answer
      include JSON::Serializable

      MAIN         = "main"
      CHANGE       = "change"
      MAIN_FIRST   = "main_first"
      CHANGE_FIRST = "change_first"
      EDIT         = "edit"
      CHOICES      = [MAIN, CHANGE, MAIN_FIRST, CHANGE_FIRST, EDIT]
      # Characters of the lines one region may be edited to.
      MOST = 200_000

      getter choice : String
      getter text : String

      def initialize(@choice, @text = "")
      end

      # The answer a form gave; nil when it gave none. Lines that are what one of the sides has, or both together, are
      # that choice, however they got into the form.
      def self.from(region : Region, choice : String, text : String) : Answer?
        return unless choice.in?(CHOICES)
        return new(choice) unless choice == EDIT
        text = typed(region, text)
        same = (CHOICES - [EDIT]).find { |other| new(other).lines(region) == text }
        new(same || EDIT, same ? "" : text)
      end

      # A browser sends every line end as CR LF and may leave out the last one: the file's own are put back.
      private def self.typed(region : Region, text : String) : String
        text = text.gsub("\r\n", "\n")
        sides = [region.main, region.change].reject(&.empty?)
        text += "\n" if !text.empty? && !text.ends_with?('\n') && sides.all?(&.ends_with?('\n'))
        sides.any?(&.includes?("\r\n")) ? text.gsub("\n", "\r\n") : text
      end

      def edit? : Bool
        choice == EDIT
      end

      # What stands in the file in place of `region`.
      def lines(region : Region) : String
        case choice
        when MAIN         then region.main
        when CHANGE       then region.change
        when MAIN_FIRST   then Answer.both(region.main, region.change)
        when CHANGE_FIRST then Answer.both(region.change, region.main)
        else                   text
        end
      end

      protected def self.both(first : String, second : String) : String
        return first + second if first.empty? || second.empty? || first.ends_with?('\n')
        first + (second.includes?("\r\n") ? "\r\n" : "\n") + second
      end
    end
  end
end
