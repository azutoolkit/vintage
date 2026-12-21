module Vintage
  struct Search::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @query : Search::Query, @repositories : Array(Repository),
                   @repo : String, @review : Review?, @answer : Search::Answer?)
    end

    def render_html : String
      marker = @query.marker
      answer = @answer
      view data: Shell.with(@shell, {
        "action"       => "/#{@organization.slug}/search",
        "q"            => @query.text,
        "path"         => @query.path,
        "regex"        => @query.regex,
        "exact"        => @query.match_case,
        "word"         => @query.word,
        "repo"         => @repo,
        "repositories" => @repositories.map(&.name),
        "review"       => @review.try { |review| {"number" => review.number, "label" => review.label, "title" => review.title, "href" => "/#{@organization.slug}/reviews/#{review.number}"} },
        "searched"     => !answer.nil?,
        "refusal"      => answer.try(&.refusal) || "",
        "matches"      => answer.try(&.matches) || 0,
        "summary"      => answer ? summary(answer) : "",
        "left_out"     => answer.try(&.left_out) || [] of String,
        "results"      => (answer.try(&.results) || [] of Search::Result).select { |result| result.matches > 0 || !result.problem.empty? }.map { |result| result_data(result, marker) },
      })
    end

    private def summary(answer : Search::Answer) : String
      files = answer.results.sum(&.files.size)
      return "Nothing found." if answer.matches == 0
      "#{answer.matches} matching #{answer.matches == 1 ? "line" : "lines"} in #{files} #{files == 1 ? "file" : "files"}"
    end

    private def result_data(result : Search::Result, marker : Regex?)
      repository = result.repository
      # Only a repository on GitHub has a page for a file at a commit.
      blob = Hosts.current.is_a?(Hosts::GitHubApp) && !result.sha.empty? ? "#{GitHub::WEB_URL}/#{repository.full_name}/blob/#{result.sha}/" : ""
      {
        "name"    => repository.full_name,
        "sha"     => result.sha.empty? ? "" : result.sha[0, 7],
        "at"      => @review ? "" : repository.default_branch,
        "fetched" => Glance.ago(repository.fetched_at),
        "matches" => result.matches,
        "cut"     => result.cut,
        "problem" => result.problem,
        "files"   => result.files.map do |file|
          slash = file.path.rindex('/')
          href = blob.empty? ? "" : blob + file.path.split('/').map { |part| URI.encode_path_segment(part) }.join('/')
          {
            "dir"  => slash ? file.path[0..slash] : "",
            "name" => slash ? file.path[(slash + 1)..] : file.path,
            "hits" => file.lines.count(&.match),
            "href" => href,
            "html" => Search::Html.lines(file.lines, marker, href),
          }
        end,
      }
    end
  end
end
