module Vintage
  struct Inbox::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repositories : Int64,
                   @rows : Array(Reviews::Listing::Row), @filterable : Array(Repository), @filter : String?)
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "repository_count" => @repositories,
        "suspended"        => @organization.state == Organization::SUSPENDED,
        "reviews"          => @rows.map { |row| row(row) },
        "filterable"       => @filterable.map { |repository| {"name" => repository.name, "selected" => repository.name == @filter} },
        "filter"           => @filter || "",
      })
    end

    private def row(row : Reviews::Listing::Row)
      review = row.review
      revision = row.revision
      {
        "href"       => "/#{@organization.slug}/reviews/#{review.number}",
        "label"      => review.label,
        "title"      => review.title,
        "author"     => review.author_name,
        "agent"      => review.by_agent?,
        "repository" => row.repository.name,
        "revision"   => revision.try(&.label) || "",
        "state"      => revision.try(&.state) || Revision::PENDING,
        "files"      => revision.try(&.files_count) || 0,
        "additions"  => revision.try(&.additions) || 0,
        "deletions"  => revision.try(&.deletions) || 0,
        "updated_at" => review.updated_at,
      }
    end
  end
end
