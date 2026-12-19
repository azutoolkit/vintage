module Vintage
  struct Landing::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @summaries : Array(Landing::Board::Summary),
                   @stopped : Array(Landing::Board::Stopped))
    end

    def render_html : String
      names = @summaries.to_h { |summary| {summary.repository.id.not_nil!, summary.repository.name} }
      view data: Shell.with(@shell, {
        "events"       => "/#{@organization.slug}/events/landing",
        "repositories" => @summaries.map { |summary| row(summary) },
        "stopped"      => Landing::Words.stopped(@organization, @stopped, names),
      })
    end

    private def row(summary : Landing::Board::Summary)
      repository = summary.repository
      dot, health = Landing::Words.health(summary.health, repository.default_branch)
      {
        "name"     => repository.name,
        "href"     => "/#{@organization.slug}/landing/#{repository.name}",
        "branch"   => repository.default_branch,
        "on"       => repository.landing_enabled && !repository.archived,
        "archived" => repository.archived,
        "dot"      => dot,
        "health"   => health,
        "line"     => Landing::Words.line(summary.queued, summary.testing),
        "busy"     => summary.queued + summary.testing > 0,
        "stopped"  => summary.stopped,
      }
    end
  end
end
