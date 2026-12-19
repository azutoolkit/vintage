module Vintage
  struct Reviews::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    CHANGES = {
      Diff::Change::ADDED => "Added", Diff::Change::DELETED => "Deleted", Diff::Change::RENAMED => "Renamed",
      Diff::Change::COPIED => "Copied", Diff::Change::RETYPED => "Type changed",
    }

    def initialize(@shell : Shell::Data, @organization : Organization, @view : Reviews::Workspace,
                   @messages : Hash(String, String))
    end

    def render_html : String
      review = @view.review
      selected = @view.selected
      base = "/#{@organization.slug}/reviews/#{review.number}"
      view data: Shell.with(@shell, {
        "base"       => base,
        "messages"   => @messages,
        "review"     => review_data(review),
        "revisions"  => @view.revisions.map { |revision| revision_data(revision, base) },
        "revision"   => selected ? revision_data(selected, base) : nil,
        "tabs"       => tabs(base),
        "comparing"  => @view.from.try(&.label) || "",
        "base_moved" => @view.base_moved?,
        "truncated"  => @view.truncated?,
        "focused"    => @view.focused?,
        "error"      => @view.error || "",
        "outdated"   => outdated,
        "refresh"    => selected.try(&.pending?) == true,
        "files"      => @view.files.map { |shown| file_data(shown, base, selected) },
        "totals"     => {"files" => @view.files.size, "additions" => @view.additions, "deletions" => @view.deletions},
      })
    end

    private def review_data(review : Review)
      repository = @view.repository
      {
        "label"       => review.label,
        "number"      => review.number,
        "title"       => review.title,
        "intent"      => review.intent,
        "why"         => review.why,
        "author"      => review.author_name,
        "agent"       => review.by_agent?,
        "status"      => review.status,
        "open"        => review.open?,
        "repository"  => repository.full_name,
        "source"      => review.source_ref || "",
        "target"      => review.base_ref,
        "opened_at"   => review.created_at,
        "inbox"       => "/#{@organization.slug}/inbox",
        "repo_filter" => "/#{@organization.slug}/inbox?repository=#{URI.encode_www_form(repository.name)}",
      }
    end

    private def revision_data(revision : Revision, base : String)
      {
        "number"    => revision.number,
        "label"     => revision.label,
        "state"     => revision.state,
        "error"     => revision.error || "",
        "head"      => revision.head_sha.try(&.[0, 7]) || "",
        "base"      => revision.base_sha.try(&.[0, 7]) || "",
        "requested" => revision.requested_ref,
        "author"    => revision.author_name,
        "at"        => revision.created_at,
        "files"     => revision.files_count,
        "additions" => revision.additions,
        "deletions" => revision.deletions,
        "current"   => revision.id == @view.selected.try(&.id) && !@view.comparing?,
        "href"      => "#{base}?rev=#{revision.number}",
      }
    end

    # The revision switcher: the last few revisions, and "what changed since the one before" for the one shown.
    private def tabs(base : String) : Array(Hash(String, String | Bool))
      tabs = [] of Hash(String, String | Bool)
      selected = @view.selected
      @view.revisions.last(5).each do |revision|
        tabs << {"label" => revision.label, "href" => "#{base}?rev=#{revision.number}",
                 "current" => revision.id == selected.try(&.id) && !@view.comparing?,
                 "name" => "Revision #{revision.number}"}
      end
      if selected && selected.ready? && (previous = @view.revisions.reverse.find { |r| r.ready? && r.number < selected.number })
        tabs << {"label" => "#{previous.label} → #{selected.label}",
                 "href" => "#{base}?from=#{previous.number}&rev=#{selected.number}", "current" => @view.comparing?,
                 "name" => "What changed from revision #{previous.number} to revision #{selected.number}"}
      end
      tabs
    end

    # Set when a newer revision than the one on screen has been read.
    private def outdated : String
      selected = @view.selected
      newest = @view.latest_ready
      return "" unless selected && newest && newest.number > selected.number
      newest.label
    end

    private def file_data(shown : Reviews::Workspace::Shown, base : String, selected : Revision?)
      change = shown.change
      slash = change.path.rindex('/')
      {
        "anchor"    => shown.anchor,
        "path"      => change.path,
        "dir"       => slash ? change.path[0..slash] : "",
        "name"      => slash ? change.path[(slash + 1)..] : change.path,
        "old_path"  => change.old_path || "",
        "change"    => CHANGES[change.change]? || "",
        "additions" => change.additions,
        "deletions" => change.deletions,
        "binary"    => change.binary,
        "too_large" => change.too_large,
        "empty"     => change.hunks.empty?,
        "drawn"     => shown.drawn,
        "alone"     => shown.id && selected ? "#{base}?rev=#{selected.number}&file=#{shown.id}" : "",
        "html"      => shown.drawn ? Reviews::DiffHtml.hunks(change.hunks, shown.anchor) : "",
      }
    end
  end
end
