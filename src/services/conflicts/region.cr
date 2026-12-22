module Vintage
  module Conflicts
    # One place where both sides changed the same lines, as text with its line ends: the lines both started from,
    # those of the target branch and those of the change. The lines around it merged by themselves.
    class Region
      getter before : String
      getter main : String
      getter change : String
      # The number of the first line on each side; nil when it could not be told.
      property main_start : Int32?
      property change_start : Int32?

      def initialize(@before, @main, @change)
      end

      def self.lines(text : String) : Array(String)
        text.lines
      end

      # The first and last line on the target branch; nil when it has none there.
      def main_range : {Int32, Int32}?
        count = Region.lines(main).size
        main_start.try { |start| {start, start + count - 1} } if count > 0
      end

      # Which lines of `side` are not in `before`, by index: what that side did.
      def added(side : String) : Set(Int32)
        old, new = Region.lines(before), Region.lines(side)
        all = (0...new.size).to_set
        # Past this the comparison is worth more time than it saves the reader.
        return all if old.empty? || old.size.to_i64 * new.size > 250_000
        width = new.size + 1
        common = Slice(Int32).new((old.size + 1) * width, 0)
        (old.size - 1).downto(0) do |i|
          (new.size - 1).downto(0) do |j|
            common[i * width + j] = old[i] == new[j] ? common[(i + 1) * width + j + 1] + 1 : Math.max(common[(i + 1) * width + j], common[i * width + j + 1])
          end
        end
        i = j = 0
        while i < old.size && j < new.size
          if old[i] == new[j]
            all.delete(j)
            i += 1
            j += 1
          elsif common[(i + 1) * width + j] >= common[i * width + j + 1]
            i += 1
          else
            j += 1
          end
        end
        all
      end
    end
  end
end
