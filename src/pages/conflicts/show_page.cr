module Vintage
  struct Conflicts::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    # Lines drawn of one side of a conflict, and characters of a review's intent.
    LINES  = 200
    INTENT = 280

    # `visibility` is the viewer's own: what other reviews say is shown as that lets them see it.
    def initialize(@shell : Shell::Data, @organization : Organization, @review : Review, @repository : Repository,
                   @reading : Conflicts::Reading, @visibility : Repositories::Visibility)
    end

    def render_html : String
      number = 0
      files = @reading.files.map_with_index(1) do |file, position|
        {
          "path"    => file.merged.path,
          "anchor"  => "file-#{position}",
          "refusal" => file.merged.refusal,
          "regions" => file.merged.regions.zip(file.evidence).map { |region, found| region_data(file.merged.path, region, found, number += 1) },
        }
      end
      view data: Shell.with(@shell, {
        "inbox"  => "/#{@organization.slug}/inbox",
        "base"   => "/#{@organization.slug}/reviews/#{@review.number}",
        "review" => {
          "label" => @review.label, "title" => @review.title, "target" => @review.base_ref,
          "source" => @review.source_ref || "", "intent" => clip(@review.intent || ""),
          "revision" => @reading.revision.try { |revision| "v#{revision.number}" } || "",
        },
        "clean"    => @reading.clean?,
        "problem"  => @reading.problem,
        "hidden"   => @reading.hidden > 0 ? Repositories::Visibility.sentence(@reading.hidden) : "",
        "files"    => files,
        "total"    => number,
        "commands" => @reading.files.empty? && @reading.hidden == 0 ? "" : commands,
      })
    end

    private def region_data(path : String, region : Conflicts::Region, found : Conflicts::Evidence::Found, number : Int32)
      language = Reviews::Syntax.language(path)
      {
        "number"  => number,
        "before"  => side("Before", "There were no lines here: both sides added some.", region.before, nil, Set(Int32).new, language),
        "main"    => side("On #{@review.base_ref} now", "#{@review.base_ref} removed these lines.", region.main, region.main_start, region.added(region.main), language),
        "change"  => side("This change", "This change removed these lines.", region.change, region.change_start, region.added(region.change), language),
        "exact"   => found.exact,
        "more"    => found.more,
        "sources" => found.sources.map { |source| source_data(source) },
      }
    end

    # `code` is drawn, and escaped, by `Reviews::DiffHtml`; `note` says what is not in it.
    private def side(name : String, missing : String, text : String, start : Int32?, added : Set(Int32), language : Reviews::Syntax::Language?)
      lines = Conflicts::Region.lines(text)
      cut = lines.size - LINES
      {
        "name"    => name,
        "missing" => missing,
        "empty"   => lines.empty?,
        "where"   => start && !lines.empty? ? (lines.size == 1 ? "Line #{start}" : "Lines #{start}–#{start + lines.size - 1}") : "",
        "code"    => Reviews::DiffHtml.version(lines.first(LINES).map(&.[0, Reviews::Peek::WIDTH]), start, added, language),
        "note"    => cut > 0 ? "#{cut} more #{cut == 1 ? "line" : "lines"}." : "",
      }
    end

    private def source_data(source : Conflicts::Evidence::Source)
      review = source.review
      {
        "review" => review ? review.label : "",
        "href"   => review ? "/#{@organization.slug}/reviews/#{review.number}" : "",
        "title"  => seen(review ? review.title : source.summary),
        "intent" => review ? clip(seen(review.intent || "")) : "",
        "sha"    => source.sha[0, 7],
        "author" => review ? review.author_name : source.author,
        "ago"    => Glance.ago(source.at),
      }
    end

    private def seen(text : String) : String
      @visibility.scrub(@repository, text)
    end

    private def clip(text : String) : String
      text = text.gsub(/\s+/, " ").strip
      text.size > INTENT ? "#{text[0, INTENT].rstrip}…" : text
    end

    # What resolves it on the author's machine. A branch name may hold characters a shell reads: each is quoted.
    private def commands : String
      target = Process.quote_posix("origin/#{@review.base_ref}")
      if source = @review.source_ref.presence
        branch = Process.quote_posix(source)
        ["git fetch origin", "git switch #{branch}", "git pull --ff-only", "git merge #{target}",
         "# resolve the files, then", "git add -A && git commit --no-edit", "git push origin #{branch}"].join('\n')
      else
        head = @reading.revision.try(&.head_sha) || "HEAD"
        ["git fetch origin", "git switch --detach #{head}", "git merge #{target}",
         "# resolve the files, then", "git add -A && git commit --no-edit"].join('\n')
      end
    end
  end
end
