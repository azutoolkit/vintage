module Vintage
  struct Insights::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @report : Insights::Report, @repo : String)
    end

    def render_html : String
      window = @report.window
      longest = @report.waits.compact_map(&.times.median).max? || Time::Span.zero
      view data: Shell.with(@shell, {
        "days"     => window.days,
        "repo"     => @repo,
        "base"     => base,
        "windows"  => Insights::DAYS.map { |days| {"days" => days, "href" => href(days, @repo), "current" => days == window.days} },
        "all_href" => href(window.days, ""),
        "flows"    => @report.flows.map { |flow| flow(flow) },
        "capped"   => @report.flows.any?(&.capped),
        "landings" => landings(@report.landings),
        "ci"       => Insights::CiPart.new(@report.ci, window.days, @organization, @repo.empty?).data,
        "waits"    => @report.waits.map { |wait| wait(wait, longest) },
      })
    end

    private def base : String
      "/#{@organization.slug}/insights"
    end

    private def href(days : Int32, repo : String) : String
      query = URI::Params.build do |params|
        params.add "days", days.to_s unless days == 30
        params.add "repo", repo unless repo.empty?
      end
      query.empty? ? base : "#{base}?#{query}"
    end

    private def times(label : String, times : Insights::Times)
      {
        "label"  => label,
        "median" => Insights::Words.span(times.median),
        "p90"    => (p90 = Insights::Words.span(times.p90)) == Insights::Words.span(times.median) ? "" : p90,
        "empty"  => times.count.zero?,
      }
    end

    private def flow(flow : Insights::Flow)
      {
        "name"   => flow.repository.name,
        "href"   => href(@report.window.days, flow.repository.name),
        "opened" => flow.opened,
        "landed" => flow.landed,
        "spans"  => [times("Opened to approved", flow.approved), times("Approved to asked", flow.asked),
                    times("Asked to landed", flow.landing)],
        "capped" => flow.capped,
      }
    end

    private def review_link(review : Review?)
      return {"label" => "", "href" => ""} unless review
      {"label" => review.label, "href" => "/#{@organization.slug}/reviews/#{review.number}"}
    end

    private def landings(landings : Insights::Landings)
      {
        "landed"       => landings.landed,
        "stopped"      => landings.stopped,
        "cancelled"    => landings.cancelled,
        "share"        => landings.stopped_share.try(&.to_s) || "",
        "proved"       => landings.proved,
        "trusted"      => landings.trusted,
        "proved_share" => landings.proved_share.try(&.to_s) || "",
        "any"          => landings.landed + landings.stopped + landings.cancelled > 0,
        "reasons"      => landings.reasons.map do |reason|
          {"label" => Insights::Words.reason(reason.kind), "count" => reason.count, "latest" => review_link(reason.latest)}
        end,
      }
    end

    private def wait(wait : Insights::Wait, longest : Time::Span)
      median = wait.times.median
      bar = median && longest > Time::Span.zero ? (median.total_seconds * 10 / longest.total_seconds).round.to_i.clamp(1, 10) : 0
      {
        "team"    => Insights::Words.team(wait.team),
        "reviews" => wait.reviews,
        "median"  => Insights::Words.span(median),
        "met"     => wait.times.count,
        "bar"     => bar,
        "waiting" => wait.waiting,
        "longest" => wait.longest.try { |found| review_link(found.review).merge({"waited" => Insights::Words.span(found.waited)}) } || {"label" => "", "href" => "", "waited" => ""},
      }
    end
  end
end
