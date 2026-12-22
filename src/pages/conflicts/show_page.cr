module Vintage
  struct Conflicts::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    # Lines drawn of one side of a conflict, and characters of a review's intent.
    LINES  = 200
    INTENT = 280

    # `visibility` is the viewer's own: what other reviews say is shown as that lets them see it. `refusal` says why the
    # viewer cannot resolve the conflicts here; `draft` holds what they have decided so far.
    def initialize(@shell : Shell::Data, @organization : Organization, @review : Review, @repository : Repository,
                   @reading : Conflicts::Reading, @visibility : Repositories::Visibility, @refusal : String?,
                   @draft : Conflicts::Resolution, @approves : Bool, @messages : Hash(String, String),
                   @suggestion : ConflictSuggestion?, @offered : Bool)
      @proposals = Conflicts::Suggest.proposals(@suggestion)
    end

    def render_html : String
      number = 0
      files = @reading.files.map_with_index(1) do |file, position|
        {
          "path"    => file.merged.path,
          "anchor"  => "file-#{position}",
          "refusal" => file.merged.refusal,
          "regions" => file.merged.regions.zip(file.evidence).zip(file.keys).map { |(region, found), key| region_data(file.merged.path, region, found, key, number += 1) },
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
        "refusal"  => @refusal || "",
        "form"     => form_data,
        "messages" => @messages,
        "live"     => "/#{@organization.slug}/reviews/#{@review.number}/events",
        "commands" => @reading.files.empty? && @reading.hidden == 0 ? "" : commands,
      })
    end

    private def region_data(path : String, region : Conflicts::Region, found : Conflicts::Evidence::Found, key : String, number : Int32)
      language = Reviews::Syntax.language(path)
      {
        "number"  => number,
        "before"  => side("Before", "There were no lines here: both sides added some.", region.before, nil, Set(Int32).new, language),
        "main"    => side("On #{@review.base_ref} now", "#{@review.base_ref} removed these lines.", region.main, region.main_start, region.added(region.main), language),
        "change"  => side("This change", "This change removed these lines.", region.change, region.change_start, region.added(region.change), language),
        "exact"   => found.exact,
        "more"    => found.more,
        "sources" => found.sources.map { |source| source_data(source) },
        "answer"  => @refusal ? {"shown" => false} : answer_data(path, region, key),
      }
    end

    # The choices for one conflict. A rule fills in the form of one that is not decided yet and says so; the lines to
    # edit start as both sides, so that nothing is lost by not noticing it.
    private def answer_data(path : String, region : Conflicts::Region, key : String)
      answer = @draft.answers[key]?
      rule = Conflicts::Rules.for(path, region, @review.base_ref)
      chosen = answer ? answer.choice : rule.try(&.choice)
      both = Conflicts::Answer.new(Conflicts::Answer::MAIN_FIRST)
      lines = (answer && answer.edit? ? answer : both).lines(region)
      {
        "shown"    => true,
        "key"      => key,
        "decided"  => !answer.nil?,
        "rule"     => rule ? rule.reason : "",
        "proposal" => proposal(path, region, key),
        "options"  => options(region).map { |choice, words| {"value" => choice, "words" => words, "checked" => choice == chosen} },
        "lines"    => lines,
        "rows"     => (lines.count('\n') + 2).clamp(4, 24),
      }
    end

    # What the model proposes here. Taking it is one more choice, which is never the one that is filled in.
    private def proposal(path : String, region : Conflicts::Region, key : String)
      found = @proposals[key]? || return {"shown" => false, "id" => key}
      answer = Conflicts::Answer.from(region, Conflicts::Answer::EDIT, found.lines) || return {"shown" => false, "id" => key}
      same = options(region).find { |choice, _| choice == answer.choice && !answer.edit? }
      {
        "shown"  => true,
        "id"     => key,
        "choice" => Conflicts::Suggest::CHOICE,
        "reason" => found.reason,
        "same"   => same ? same[1] : "",
        "lines"  => side("The model's lines", "It leaves the lines out.", answer.lines(region), nil, Set(Int32).new, Reviews::Syntax.language(path)),
      }
    end

    # Where asking the model stands.
    private def suggestion_data
      row = @suggestion
      {
        "offered" => @offered && (row.nil? || row.state == ConflictSuggestion::FAILED),
        "pending" => row.try(&.pending?) || false,
        "failed"  => row && row.state == ConflictSuggestion::FAILED ? row.reason || "" : "",
        "found"   => @proposals.size,
        "model"   => row.try(&.model) || "",
      }
    end

    private def options(region : Conflicts::Region) : Array({String, String})
      main, change = region.main.empty?, region.change.empty?
      found = [
        {Conflicts::Answer::MAIN, main ? "Leave the lines out, as #{@review.base_ref} does" : "Keep #{@review.base_ref}'s"},
        {Conflicts::Answer::CHANGE, change ? "Leave the lines out, as this change does" : "Keep this change's"},
      ]
      unless main || change
        found << {Conflicts::Answer::MAIN_FIRST, "Keep both, #{@review.base_ref}'s first"}
        found << {Conflicts::Answer::CHANGE_FIRST, "Keep both, this change's first"}
      end
      found << {Conflicts::Answer::EDIT, "Edit the lines"}
    end

    # The preview, and what is left to do before the resolution can be committed.
    private def form_data
      return {"shown" => false} if @refusal || @reading.files.empty?
      changes = @draft.changes
      {
        "shown"    => true,
        "head"     => @reading.head,
        "target"   => @reading.target,
        "left"     => @draft.undecided,
        "done"     => @draft.done?,
        "suggest"  => suggestion_data,
        "summary"  => Conflicts::Draft.summary(@draft.answers.values, @review.base_ref),
        "typed"    => @draft.typed? && @approves,
        "previews" => @draft.decided.map { |file| preview(file, changes) },
      }
    end

    private def preview(file : Conflicts::Reading::File, changes : Array(Diff::FileChange))
      path = file.merged.path
      change = changes.find { |found| found.path == path }
      {
        "path" => path,
        "note" => change.nil? || change.hunks.empty? ? (change.try(&.too_large) ? "The difference is too large to show." : "The same as on #{@review.base_ref}.") : "",
        "code" => change ? Reviews::DiffHtml.hunks(change.hunks, "preview", language: Reviews::Syntax.language(path)) : "",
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
