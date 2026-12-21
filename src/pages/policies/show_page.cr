module Vintage
  struct Policies::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @admin : Bool, @draft : String?,
                   @rows : Array(Reviews::Listing::Row), @trial : {Reviews::Listing::Row, Policy::Status}?,
                   @messages : Hash(String, String))
    end

    def render_html : String
      saved = @organization.policy || ""
      document, problems = parsed(saved)
      draft_problems = @draft.try { |text| parsed(text)[1] } || [] of String
      teams = Policy::Teams.for(@organization)
      view data: Shell.with(@shell, {
        "admin"       => @admin,
        "messages"    => @messages,
        "rules"       => document.rules.map { |rule| rule_data(rule, teams) },
        "default"     => Policy::Describe.approvals(nil, document.default_approvals),
        "reverts"     => document.revert_approvals.try { |count| Policy::Describe.reverts(count) } || "",
        "sole"        => document.sole_maintainer?,
        "rule_count"  => document.rules.size + (document.revert_approvals ? 2 : 1) + (document.sole_maintainer? ? 1 : 0),
        "custom"      => !saved.strip.empty?,
        "text"        => @draft || (saved.strip.empty? ? Policy::EXAMPLE : saved),
        "example"     => saved.strip.empty? && @draft.nil?,
        "draft"       => !@draft.nil?,
        "problems"    => @draft ? draft_problems : problems,
        "tags"        => Semantic::Tag::ALL.map { |tag| {"name" => tag, "label" => Semantic::Tag::LABELS[tag]? || tag} },
        "file"        => Policy::REPOSITORY_FILE,
        "reviews"     => @rows.select(&.rated).map { |row| review_data(row) },
        "trial"       => trial_data,
        "policy_path" => "/#{@organization.slug}/settings/policy",
      })
    end

    private def parsed(text : String) : {Policy::Document, Array(String)}
      {Policy::Document.parse(text), [] of String}
    rescue ex : Policy::Invalid
      {Policy::Document.empty, ex.problems}
    end

    private def rule_data(rule : Policy::Rule, teams : Policy::Teams)
      team = rule.team
      {
        "name"    => rule.name,
        "when"    => Policy::Describe.when(rule),
        "then"    => Policy::Describe.then(rule),
        "unknown" => team && !teams.known?(team) ? "@#{team} is not a team of #{@organization.login} on GitHub. Until it is, nobody can give this approval." : "",
      }
    end

    private def review_data(row : Reviews::Listing::Row)
      {
        "number"   => row.review.number,
        "label"    => "#{row.repository.name} · #{row.review.title}",
        "selected" => @trial.try { |trial| trial[0].review.id == row.review.id } || false,
      }
    end

    private def trial_data
      return {"shown" => false} unless trial = @trial
      row, status = trial
      {
        "shown"     => true,
        "title"     => "#{row.review.label} #{row.review.title}",
        "href"      => "/#{@organization.slug}/reviews/#{row.review.number}",
        "waived"    => status.waived?,
        "waived_by" => status.requirements.waived_by || "",
        "problems"  => status.requirements.problems,
        "lines"     => status.lines.map do |line|
          {
            "met"      => line.met?,
            "sentence" => line.sentence,
            "rule"     => "#{line.need.rule} · #{line.have} of #{line.need.approvals}",
            "source"   => line.need.source == Policy::Need::REPOSITORY ? "#{row.repository.name}/#{Policy::REPOSITORY_FILE}" : "",
          }
        end + (status.proof_line.try { |line| [{"met" => line.met?, "sentence" => line.sentence, "rule" => "#{line.rule} · a proof", "source" => ""}] } || [] of Hash(String, String | Bool)),
      }
    end
  end
end
