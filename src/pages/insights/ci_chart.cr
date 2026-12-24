module Vintage
  module Insights
    # Where the marks of a chart go. The drawing is an SVG without a viewBox: across, everything is a share of the width
    # ("12.5%"), so it fits a phone and a wide screen with the same text size; down, everything is in pixels.
    module CiChart
      # The plot: the line above the columns is where a column under the pointer says its numbers.
      TOP    =  28
      BASE   = 168
      HEIGHT = 192
      # A mark nobody can see says "nothing happened".
      LEAST = 2
      GAP   = 2
      STEPS = [1, 2, 5]

      # The values an axis names, from 0 to at least `highest`: three or four of them, all whole.
      def self.ticks(highest : Float64) : Array(Int32)
        wanted = {highest.ceil.to_i, 1}.max
        step = (0..9).each do |power|
          found = STEPS.map { |each| each * 10 ** power }.find { |each| each * 4 >= wanted }
          break found if found
        end || wanted
        (0..(wanted / step).ceil.to_i).map { |index| index * step }
      end

      def self.y(value : Float64, top : Int32) : Int32
        (BASE - (value / top) * (BASE - TOP)).round.to_i
      end

      # The middle of column `index` of `count`, and a column's width.
      def self.x(index : Int32, count : Int32) : String
        percent((index + 0.5) * 100 / count)
      end

      def self.percent(value : Float64) : String
        "#{value.round(3)}%"
      end

      # Which columns carry a date, counted back from the last one, which always does.
      def self.labelled?(index : Int32, count : Int32) : Bool
        every = count <= 7 ? 1 : (count <= 14 ? 4 : 7)
        (count - 1 - index) % every == 0
      end

      # A stacked column as its two bars, the failed one on the baseline, where columns compare best.
      def self.stack(failed : Int32, passed : Int32, top : Int32) : {Bar?, Bar?}
        bottom = failed.zero? ? nil : bar(failed, top, BASE)
        upper = passed.zero? ? nil : bar(passed, top, bottom ? bottom.y - GAP : BASE)
        {bottom, upper}
      end

      record Bar, y : Int32, height : Int32

      private def self.bar(value : Int32, top : Int32, from : Int32) : Bar
        height = {BASE - y(value.to_f, top), LEAST}.max
        Bar.new(from - height, height)
      end
    end
  end
end
