module Vintage
  # The part of the Insights page about continuous integration: its figures, its two charts and their table.
  struct Insights::CiPart
    alias Words = Insights::Words
    alias Chart = Insights::CiChart

    def initialize(@ci : Insights::CI::Summary, @days : Int32, @organization : Organization, @every_repository : Bool)
    end

    def data
      {
        "any"      => @ci.now.rounds > 0,
        "rounds"   => @ci.now.rounds,
        "figures"  => [passing, answering, recovering, flaky],
        "results"  => results,
        "times"    => times,
        "rows"     => @ci.buckets.map { |bucket| row(bucket) },
        "suspects" => @ci.suspects.map { |suspect| suspect(suspect) },
        "capped"   => @ci.capped,
        "height"   => Chart::HEIGHT,
        "base"     => Chart::BASE,
        "top"      => Chart::TOP,
        "by_week"  => @days > 31,
      }
    end

    private def figure(label : String, value : String, note : String, change : String?)
      {"label" => label, "value" => value, "note" => note, "change" => change || ""}
    end

    private def passing
      now = @ci.now
      figure "Pass rate", Words.share(now.passed_share), "#{now.passed} of #{now.rounds} passed the first time",
        Words.points(now.passed_share, @ci.before.passed_share, "better", "worse", @days)
    end

    private def answering
      times = @ci.now.times
      figure "Time to a result", Words.span(times.median), "median; 90% took at most #{Words.span(times.p90)}",
        Words.faster(times.median, @ci.before.times.median, @days)
    end

    private def recovering
      times = @ci.now.recovery
      note = case
             when longest = @ci.broken.first?
               others = @ci.broken.size - 1
               "#{longest.repository.name} has been failing for #{Words.span(longest.since)}#{others > 0 ? ", and #{others} more" : ""}"
             when times.count.zero? then "No default branch failed"
             else                        "median of #{times.count} #{times.count == 1 ? "repair" : "repairs"} of a default branch"
             end
      figure "Time to recover", Words.span(times.median), note, Words.faster(times.median, @ci.before.recovery.median, @days)
    end

    private def flaky
      now = @ci.now
      figure "Flaky commits", Words.share(now.flaky_share), "#{now.flaky} of #{now.rounds} failed, then passed unchanged",
        Words.points(now.flaky_share, @ci.before.flaky_share, "more", "fewer", @days)
    end

    private def day(bucket : Insights::CI::Bucket) : String
      last = Words.day(bucket.last)
      bucket.first == bucket.last ? last : "#{Words.day(bucket.first)} – #{last}"
    end

    private def slots(&)
      count = @ci.buckets.size
      @ci.buckets.map_with_index do |bucket, index|
        {
          "x"     => Chart.x(index, count),
          "left"  => Chart.percent(index * 100 / count),
          "width" => Chart.percent(100 / count),
          "label" => Chart.labelled?(index, count) ? Words.day(bucket.last) : "",
        }.merge(yield bucket, index)
      end
    end

    # The columns' width in pixels, by how many there are; they still have air between them on a phone.
    private def thick : Int32
      case @ci.buckets.size
      when .<= 7  then 24
      when .<= 14 then 14
      else             6
      end
    end

    private def results
      ticks = Chart.ticks((@ci.buckets.max_of? { |bucket| bucket.passed + bucket.failed } || 0).to_f)
      top = ticks.last
      {
        "ticks" => ticks.map { |tick| {"y" => Chart.y(tick.to_f, top), "label" => tick.to_s} },
        "thick" => thick,
        "half"  => thick // 2,
        "slots" => slots do |bucket, _|
          failed, passed = Chart.stack(bucket.failed, bucket.passed, top)
          {
            "failed" => bar(failed), "passed" => bar(passed),
            "says" => bucket.passed + bucket.failed == 0 ? "#{day(bucket)}: no CI" : "#{day(bucket)}: #{bucket.passed} passed, #{bucket.failed} failed",
          }
        end,
      }
    end

    private def bar(bar : Insights::CiChart::Bar?)
      {"any" => !bar.nil?, "y" => bar.try(&.y) || 0, "height" => bar.try(&.height) || 0}
    end

    private def times
      longest = @ci.buckets.compact_map(&.times.p90).max? || Time::Span.zero
      hours = longest > 3.hours
      amount = ->(span : Time::Span) { hours ? span.total_hours : span.total_minutes }
      ticks = Chart.ticks(amount.call(longest))
      top = ticks.last
      y = ->(span : Time::Span) { Chart.y(amount.call(span), top) }
      count = @ci.buckets.size
      {
        "ticks" => ticks.map { |tick| {"y" => Chart.y(tick.to_f, top), "label" => "#{tick} #{hours ? "h" : "min"}"} },
        "slots" => slots do |bucket, index|
          median, p90 = bucket.times.median, bucket.times.p90
          after = index + 1 < count ? @ci.buckets[index + 1].times : nil
          {
            "any"    => !median.nil?,
            "median" => median ? y.call(median) : 0,
            "p90"    => p90 ? y.call(p90) : 0,
            # A line goes on only to a neighbour with a value: a day without CI is a gap.
            "next"        => median && after && after.median ? Chart.x(index + 1, count) : "",
            "next_median" => after.try(&.median).try { |span| y.call(span) } || 0,
            "next_p90"    => after.try(&.p90).try { |span| y.call(span) } || 0,
            "says"        => median && p90 ? "#{day(bucket)}: #{Words.span(median)}, 90% within #{Words.span(p90)}" : "#{day(bucket)}: no CI",
          }
        end,
      }
    end

    private def row(bucket : Insights::CI::Bucket)
      {"day" => day(bucket), "passed" => bucket.passed, "failed" => bucket.failed, "median" => Words.span(bucket.times.median), "p90" => Words.span(bucket.times.p90)}
    end

    private def suspect(suspect : Insights::CI::Suspect)
      {
        "name"       => suspect.name,
        "repository" => @every_repository ? suspect.repository.name : "",
        "href"       => "/#{@organization.slug}/insights?#{URI::Params.encode({"days" => @days.to_s, "repo" => suspect.repository.name})}",
        "failed"     => suspect.failed,
        "runs"       => suspect.runs,
        "share"      => suspect.failed_share,
        "flaky"      => suspect.flaky,
        "median"     => Words.span(suspect.times.median),
      }
    end
  end
end
