module Vintage
  struct Reviews::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    CHANGES = {
      Diff::Change::ADDED => "Added", Diff::Change::DELETED => "Deleted", Diff::Change::RENAMED => "Renamed",
      Diff::Change::COPIED => "Copied", Diff::Change::RETYPED => "Type changed",
    }

    def initialize(@shell : Shell::Data, @organization : Organization, @view : Reviews::Workspace,
                   @verdict : Reviews::Verdict, @board : Threads::Board, @landing : Landing::Panel,
                   @messages : Hash(String, String), @agents : Agents::ReviewPanel? = nil,
                   @reading : Reviews::Reading = Reviews::Reading.new, @tab : String = Reviews::ShowRequest::OVERVIEW,
                   @since : Reviews::Since? = nil, @timeline : Array(Reviews::Timeline::Event) = [] of Reviews::Timeline::Event)
    end

    def render_html : String
      review = @view.review
      selected = @view.selected
      base = "/#{@organization.slug}/reviews/#{review.number}"
      stepper = @view.stepper
      findings = selected && selected.ready? && selected.intent_checked == Intent::VERSION ? Intent.findings(selected) : [] of Intent::Finding
      findings = findings.select { |found| @view.visibility.visible?(@view.repository, found.path) }
      files = @view.files.map { |shown| file_data(shown, base, selected, stepper, findings) }
      threads = threads_data(base, selected)
      view data: Shell.with(@shell, {
        "tab"        => @tab,
        "parts"      => parts(files.size),
        "journey"    => journey_data(base, stepper),
        "since"      => since_data(base),
        "working"    => working_data(base),
        "settled"    => settled(selected, findings),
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
        "files"      => files,
        "layout"     => layout_data(base, selected),
        "groups"     => groups(files),
        "risk"       => risk_data(selected, findings),
        "stepper"    => {"total" => stepper.total, "word" => stepper.word.downcase},
        "claims"     => claims_data(base, selected),
        "elsewhere"  => elsewhere_data,
        "posture"    => posture_data(base, selected, findings),
        "intent"     => intent_data(base, selected, findings),
        "approval"   => approval_data(base, selected),
        "conflicts"  => conflicts_data,
        "landing"    => landing_data(base),
        "agents"     => agents_data(base),
        "proof"      => proof_data(selected),
        "model"      => model_data(base, selected),
        "threads"    => threads,
        "live"       => live_data(base, selected),
        "hidden"     => hidden_text,
        "totals"     => {"files" => @view.files.size, "additions" => @view.additions, "deletions" => @view.deletions},
      })
    end

    # The address of a part of this page (`Reviews::ShowRequest#place`), with the revisions it shows as they are.
    private def there(part : String, anchor : String = "") : String
      query = [] of String
      selected = @view.selected
      @view.from.try { |from| query << "from=#{from.number}" }
      query << "rev=#{selected.number}" if selected && (@view.comparing? || selected.number != first_shown.try(&.number))
      @view.files.first?.try(&.id).try { |id| query << "file=#{id}" } if @view.focused?
      # Without a part the address opens the overview, unless it says what to compare or which file to show.
      query << "tab=#{part}" unless query.none?(&.matches?(/\A(from|file)=/)) && part == Reviews::ShowRequest::OVERVIEW
      "/#{@organization.slug}/reviews/#{@view.review.number}#{query.empty? ? "" : "?#{query.join('&')}"}#{anchor.empty? ? "" : "##{anchor}"}"
    end

    # The revision an address without one shows.
    private def first_shown : Revision?
      @view.latest_ready || @view.latest
    end

    # The three parts of the page. All of them are in every page: which one is in front is up to the address, and
    # without JavaScript a link to something in another part brings that part to the front.
    private def parts(files : Int32)
      [
        {"key" => Reviews::ShowRequest::OVERVIEW, "label" => "Overview", "count" => "", "id" => "open-overview", "shortcut" => "g o"},
        {"key" => Reviews::ShowRequest::DIFF, "label" => "Diff", "count" => files > 0 ? files.to_s : "", "id" => "open-diff", "shortcut" => "g d"},
        {"key" => Reviews::ShowRequest::ACTIVITY, "label" => "Activity", "count" => @board.open_count > 0 ? "#{@board.open_count} open" : "", "id" => "open-threads", "shortcut" => "g a"},
      ].map { |part| part.merge({"href" => there(part["key"]), "current" => part["key"] == @tab}) }
    end

    private def journey_data(base : String, stepper : Reviews::DiffHtml::Stepper)
      target = @verdict.target
      on_target = !target.nil? && target.id == @view.selected.try(&.id) && !@view.comparing?
      reading = Reviews::Journey::Reading.new(stepper.total, stepper.word.downcase, @board.drafts.size, on_target)
      journey = Reviews::Journey.new(@view.review, @verdict, @landing, reading, base, ->(part : String, anchor : String) { there(part, anchor) })
      {
        "steps" => journey.steps.map { |step| {"words" => step.words, "state" => step.state, "href" => step.href} },
        "next"  => {"label" => journey.next.label, "href" => journey.next.href},
      }
    end

    # Offered on the latest revision only: on an older one the page already says that there is a newer one.
    private def since_data(base : String)
      since = @since
      return {"shown" => false} if since.nil? || @view.comparing? || @view.selected.try(&.id) != since.to.id
      author = @view.review.author_name
      said = case since.answered
             when 0 then "This changed after you last reviewed it, at #{since.from.label}."
             when 1 then "#{author} answered 1 instruction in #{since.to.label}."
             else        "#{author} answered #{since.answered} instructions in #{since.to.label}."
             end
      {
        "shown"  => true,
        "agent"  => since.answered > 0,
        "said"   => said,
        "action" => "Review what changed (#{since.from.label} → #{since.to.label})",
        "href"   => "#{base}?from=#{since.from.number}&rev=#{since.to.number}",
      }
    end

    # The instructions the review's agent has not answered: how many, what it says it is doing, and taking them back.
    private def working_data(base : String)
      tasks = @board.entries.compact_map(&.task).select(&.live?)
      return {"shown" => false} if tasks.empty?
      agent = @view.review.author_name
      held = tasks.find { |task| task.state == AgentTask::CLAIMED }
      count = tasks.size == 1 ? "1 instruction" : "#{tasks.size} instructions"
      {
        "shown"  => true,
        "held"   => !held.nil?,
        "said"   => held ? "#{agent} is working on #{count}." : "#{agent} has #{count} waiting.",
        "detail" => held ? (held.progress || "") : (ABSENCES[absence.try(&.[0]) || ""]? || ""),
        "action" => @board.can_write? && @view.review.open? ? "#{base}/instructions/recall" : "",
        "take"   => tasks.size == 1 ? "Take it back" : "Take them back",
      }
    end

    # Why nothing is happening yet, in the strip above the parts; the thread says it in full.
    ABSENCES = {"revoked" => "Its token was revoked.", "never" => "It has not connected yet.", "offline" => "It is offline."}

    # What was checked and needs nobody: one line on the overview. What found something, or failed, has a panel of
    # its own there instead. A check that did not run says so, or is not named at all; it is never drawn as passed.
    private def settled(selected : Revision?, findings : Array(Intent::Finding))
      return [] of Hash(String, String) unless selected && selected.ready?
      items = [] of {String, Bool}
      items << {"Matches its description", true} if selected.intent_checked == Intent::VERSION && findings.empty?
      proof = Proofs.of(selected)
      if proof || Proofs.declared(@view.review)
        state = proof.try(&.state)
        items << {SETTLED_PROOFS[state]? || "No proof yet", state == Proof::PROVED} unless state == Proof::UNPROVED
      end
      if check = Invariants.of(selected)
        found = Invariants.findings(check).any? { |finding| @view.visibility.visible?(@view.repository, finding.path.presence) }
        items << {SETTLED_MODELS[check.state]? || "Model check did not run", check.state == "done"} unless found
      end
      items << {"Merges cleanly", true} if selected.id == @verdict.target.try(&.id) && Conflicts.clean?(@view.review, selected)
      items.map { |words, done| {"words" => words, "state" => done ? Reviews::Journey::DONE : Reviews::Journey::TODO} }
    end

    SETTLED_PROOFS = {
      Proof::PROVED => "Proved", Proof::BUILDING => "Being proved", Proof::TESTING => "Being proved", Proof::CANCELLED => "Proof stopped",
    }
    SETTLED_MODELS = {"done" => "Model check found nothing", "pending" => "Model check is reading"}

    # What the organization's rules keep from the viewer on this page, in a sentence; empty when nothing.
    private def hidden_text : String
      parts = [] of String
      parts << Repositories::Visibility.sentence(@view.hidden) if @view.hidden > 0
      if @board.hidden > 0
        parts << "So #{@board.hidden == 1 ? "is 1 thread" : "are #{@board.hidden} threads"} on #{@view.hidden == 1 && @board.hidden == 1 ? "it" : "them"}."
      end
      parts << "Someone who sees all of it approves this change." unless parts.empty?
      parts.join(" ")
    end

    # A sentence Vintage wrote, without the paths the viewer may not see.
    private def seen(text : String) : String
      @view.visibility.scrub(@view.repository, text)
    end

    # The approval panel: what the latest revision needs, who gave it, and what the viewer can do.
    private def approval_data(base : String, selected : Revision?)
      target = @verdict.target
      status = @verdict.status
      return {"shown" => false} unless target && status

      elsewhere = selected.try(&.id) != target.id
      state = status.waived? ? "waived" : (status.satisfied? ? "met" : "waiting")
      note = if @verdict.mine?
               "You approved #{target.label}."
             elsif refusal = @verdict.refusal
               refusal
             elsif elsewhere
               "You are reading #{selected.try(&.label)}. Approval goes to #{target.label}, the latest."
             elsif status.satisfied?
               status.waived? ? "" : "It has what it needs. Yours is optional."
             elsif !status.proof_met?
               @verdict.remaining.empty? ? "After yours it still needs a proof." : "After yours it still needs #{@verdict.remaining} and a proof."
             elsif @verdict.remaining.empty?
               "Your approval completes it."
             else
               "After yours it still needs #{@verdict.remaining}."
             end
      waiting = status.open.empty? ? "Waiting for a proof" : "Waiting for approval"
      {
        "shown"     => true,
        "label"     => target.label,
        "revision"  => target.number,
        "state"     => state,
        "headline"  => @view.review.closed? && state == "waiting" ? "Closed" : {"waived" => "No approval needed", "met" => trusted_only?(status) ? "No approval needed" : "Approved", "waiting" => waiting}[state],
        "waived_by" => status.requirements.waived_by || "",
        "lines"     => status.lines.map { |line| line_data(line) } + proof_rows(status),
        "problems"  => status.requirements.problems.map { |problem| seen(problem) },
        "others"    => others(status),
        "mine"      => @verdict.mine?,
        "can"       => @verdict.can_approve? && !elsewhere,
        "flagged"   => Reviews::Approve.flagged?(@view.review, target),
        "note"      => note,
        "target"    => elsewhere ? "#{base}?rev=#{target.number}" : "",
        "uncounted" => uncounted(status),
      }
    end

    VERDICTS = {
      AgentVerdict::APPROVE => {"Approved", "ok"}, AgentVerdict::CHANGES => {"Asked for changes", "hi"},
      AgentVerdict::COMMENT => {"Commented", "quiet"},
    }

    # The agent review panel: what reviewer agents said, which are still reviewing, and whom the viewer may ask.
    private def agents_data(base : String)
      panel = @agents
      return {"shown" => false} unless panel && panel.shown?
      {
        "shown"     => true,
        "rule"      => panel.rule || "",
        "uncounted" => panel.uncounted || "",
        "verdicts"  => panel.verdicts.map do |verdict|
          words, tone = VERDICTS[verdict.verdict]? || {verdict.verdict, "quiet"}
          {
            "agent" => verdict.agent, "label" => words, "tone" => tone, "revision" => verdict.revision,
            "current" => verdict.current, "summary" => verdict.summary, "counted" => verdict.counted,
          }
        end,
        "working" => panel.working.map do |working|
          task = working.task
          said = task.state == AgentTask::CLAIMED ? (task.progress.presence || "#{working.agent} is reviewing.") : "Waiting for #{working.agent} to pick this up."
          {
            "agent" => working.agent, "said" => said, "asker" => working.asker || "",
            "cancel" => panel.can_ask? ? "#{base}/agent_reviews/#{task.id}/cancel" : "",
          }
        end,
        "choices" => panel.choices.map(&.name),
        "action"  => "#{base}/agent_reviews",
      }
    end

    # The landing panel: where the review stands on its way to the default branch.
    # Whether the change still merges into the branch it is for, and the files that do not.
    private def conflicts_data
      review = @view.review
      found = @verdict.conflict || return {"shown" => false}
      files = found.files
      seen = files.select { |path| @view.visibility.visible?(@view.repository, path) }
      {
        "shown"  => true,
        "target" => review.base_ref,
        "source" => review.source_ref || "",
        "files"  => seen,
        "hidden" => seen.size == files.size ? "" : Repositories::Visibility.sentence(files.size - seen.size),
      }
    end

    private def landing_data(base : String)
      standing = @landing.standing
      {
        "shown"      => @landing.shown?,
        "state"      => standing.state,
        "headline"   => @landing.headline,
        "sentence"   => seen(standing.sentence),
        "checks"     => standing.checks.map { |check| {"name" => check.name, "state" => check.state, "summary" => check.summary || ""} },
        "repair"     => repair_text,
        "can"        => @landing.can_request?,
        "held"       => @landing.held || "",
        "ready"      => @landing.ready?,
        "already"    => standing.already_there?,
        "action"     => @landing.action(@view.review.label),
        "can_cancel" => @landing.can_cancel?,
        "queue"      => "/#{@organization.slug}/landing/#{@view.repository.name}",
        "revert"     => @landing.revertible.try { |sha| {"sha" => sha, "short" => sha[0, 7], "action" => "/#{@organization.slug}/landing/#{@view.repository.name}/reverts"} },
      }
    end

    # Where the agent's repair of a change that did not land stands.
    private def repair_text : String
      task = @landing.repair
      return "" unless task && @landing.standing.stopped?
      repairing(task)
    end

    # Where the agent's repair of a proof that failed stands, while the latest proof is the failed one.
    private def proof_repair(proof : Proof?) : String
      return "" unless proof && proof.state == Proof::UNPROVED
      task = AgentTask.where(review_id: @view.review.id.not_nil!, kind: AgentTask::PROOF).order(id: :desc).first || return ""
      # A task older than the failure was for an earlier proof: this one handed nothing back (it had its tries).
      given, failed = task.created_at, proof.finished_at
      given && failed && given >= failed - 1.second ? repairing(task) : ""
    end

    private def repairing(task : AgentTask) : String
      agent = @view.review.author_name
      case task.state
      when AgentTask::QUEUED  then waiting(agent, absence).sub("pick this up", "repair it").sub("picks this up", "repairs it")
      when AgentTask::CLAIMED then task.progress.presence || "#{agent} is repairing it."
      when AgentTask::DONE    then "#{agent} answered with a new revision."
      else                         gave_up(task, "#{agent} could not repair it")
      end
    end

    # Why a task ended without an answer: what the agent said, or who took it back.
    private def gave_up(task : AgentTask, words : String) : String
      failure = task.failure.presence || "no reason given"
      failure.starts_with?("Withdrawn by") ? failure : "#{words}: #{failure}."
    end

    # What the page script needs to keep itself current: where to listen, and which revisions it shows.
    private def live_data(base : String, selected : Revision?)
      {
        "events" => "#{base}/events",
        "latest" => @view.latest_ready.try(&.number) || 0,
        "shown"  => selected.try(&.number) || 0,
      }
    end

    private def threads_data(base : String, selected : Revision?)
      entries = @board.entries.map { |entry| thread_data(entry, base, selected) }
      review = @view.review
      drafts = @board.drafts.map { |draft, row| draft_data(draft, row, base, selected) }
      {
        "items"     => entries,
        "timeline"  => timeline(groups_data(entries), base),
        "asked"     => @board.entries.count { |entry| entry.comments.any?(&.instruction) },
        "drafts"    => drafts,
        "pending"   => drafts.size == 1 ? "1 comment pending" : "#{drafts.size} comments pending",
        "batch"     => "#{base}/batch",
        "open"      => @board.open_count,
        "resolved"  => entries.size - @board.open_count,
        "compose"   => !selected.nil?,
        "revision"  => selected.try(&.number) || 0,
        "label"     => selected.try(&.label) || "",
        "lines"     => selected.try(&.ready?) == true && !@view.comparing?,
        "files"     => @view.files.first(200).map(&.change.path),
        "instruct"  => @board.can_instruct?,
        "agent"     => review.by_agent? ? review.author_name : "",
        "comparing" => @view.comparing?,
      }
    end

    # The threads in the order of the page, those sent together under one heading where the first of them is.
    private def groups_data(entries)
      groups = [] of Hash(String, String | Int64 | Bool | Array(typeof(entries.first)))
      at = {} of Int64 => Int32
      @board.entries.each_with_index do |entry, index|
        batch = entry.thread.batch_id.try { |id| @board.batches[id]? }
        if batch && (found = at[batch.id.not_nil!]?)
          groups[found]["items"].as(Array) << entries[index]
          next
        end
        group = {"batch" => !batch.nil?, "items" => [entries[index]], "at" => entry.thread.created_at.try(&.to_unix_ms) || 0_i64} of String => String | Int64 | Bool | Array(typeof(entries.first))
        if batch
          at[batch.id.not_nil!] = groups.size
          group["id"] = batch.id.not_nil!
          group["author"] = batch.author_name
          group["sent"] = batch.to_agent ? "sent to #{@view.review.author_name}" : ""
          group["ago"] = Glance.ago(batch.created_at)
        end
        groups << group
      end
      groups.each do |group|
        items = group["items"].as(Array)
        next unless group["batch"]
        group["count"] = items.size == 1 ? "1 comment" : "#{items.size} comments"
        group["open"] = items.any? { |item| item["open"] == true }
      end
      groups
    end

    # The threads and batches among what else happened to the review, oldest first.
    private def timeline(groups, base : String)
      said = groups.map { |group| {"at" => group["at"].as(Int64), "group" => group, "event" => nil} }
      happened = @timeline.map do |event|
        {"at" => event.at.to_unix_ms, "group" => nil, "event" => event_data(event, base)}
      end
      (said + happened).sort_by! { |row| row["at"].as(Int64) }
    end

    private def event_data(event : Reviews::Timeline::Event, base : String)
      {
        "kind"  => event.kind,
        "who"   => event.who,
        "agent" => event.agent,
        "text"  => event.text,
        "ago"   => Glance.ago(event.at),
        "iso"   => event.at.to_rfc3339,
        "href"  => event.revision.try { |number| "#{base}?rev=#{number}&tab=diff" } || "",
      }
    end

    private def draft_data(draft : DraftComment, row : String, base : String, selected : Revision?)
      on = @view.revisions.find { |revision| revision.id == draft.revision_id }
      {
        "id"       => draft.id,
        "row"      => row,
        "where"    => draft.path.try { |path| "#{File.basename(path)}:#{draft.line}" } || "The whole change",
        "revision" => on && on.id != selected.try(&.id) ? on.label : "",
        "body"     => draft.body,
        "html"     => Markdown.html(draft.body),
        "action"   => "#{base}/drafts/#{draft.id}",
      }
    end

    private def thread_data(entry : Threads::Board::Entry, base : String, selected : Revision?)
      thread = entry.thread
      on = entry.revision
      here = on.try(&.id) == selected.try(&.id)
      place = thread.outdated ? {thread.origin_path, thread.origin_line} : {thread.path, thread.line}
      where = place[0].try { |path| "#{File.basename(path)}:#{place[1]}" } || "The whole change"
      first = entry.comments.first?.try(&.body) || ""
      {
        "id"           => thread.id,
        "open"         => thread.open?,
        "outdated"     => thread.outdated,
        "where"        => where,
        "path"         => place[0] || "",
        "row"          => entry.row,
        "revision"     => on.try(&.label) || "",
        "here"         => here,
        "href"         => on ? "#{base}?rev=#{on.number}#thread-#{thread.id}" : "#{base}#thread-#{thread.id}",
        "snippet"      => entry.row.empty? ? (thread.snippet || "") : "",
        "removed"      => thread.side == ReviewThread::OLD_SIDE,
        "author"       => thread.author_name,
        "summary"      => first.size > 90 ? "#{first[0, 90].rstrip}…" : first,
        "resolved_by"  => thread.resolved_by || "",
        "comments"     => entry.comments.map { |comment| comment_data(comment, "#{base}/threads/#{thread.id}") },
        "replies"      => entry.comments.size <= 1 ? "" : (entry.comments.size == 2 ? "1 reply" : "#{entry.comments.size - 1} replies"),
        "expanded"     => thread.open? && !thread.outdated,
        "task"         => task_data(entry, base),
        "asked"        => entry.comments.any?(&.instruction),
        "can_resolve"  => entry.can_resolve,
        "can_instruct" => entry.instruct_refusal.nil?,
        "stuck"        => stuck?(entry) ? (entry.instruct_refusal || "") : "",
        "action"       => "#{base}/threads/#{thread.id}",
      }
    end

    # An open thread whose agent used all its attempts.
    private def stuck?(entry : Threads::Board::Entry) : Bool
      entry.thread.open? && entry.rounds >= Agents::Tasks::MAX_ROUNDS && entry.task.try(&.live?) == false
    end

    private def comment_data(comment : Comment, action : String)
      {
        "id"          => comment.id,
        "deleted_by"  => comment.deleted_by || "",
        "delete"      => @board.may_delete?(comment) ? "#{action}/comments/#{comment.id}/delete" : "",
        "author"      => comment.author_name,
        "agent"       => comment.by_agent?,
        "reviewer"    => comment.by_agent? && !comment.agent_id.nil? && comment.agent_id != @view.review.agent_id,
        "at"          => comment.created_at,
        "ago"         => Glance.ago(comment.created_at),
        "iso"         => comment.created_at.try(&.to_rfc3339) || "",
        "initials"    => Glance.initials(comment.author_name),
        "body"        => comment.body,
        "html"        => Markdown.html(comment.body),
        "instruction" => comment.instruction,
      }
    end

    # What the review's agent is doing about the thread's last instruction.
    private def task_data(entry : Threads::Board::Entry, base : String)
      task = entry.task
      return {"state" => ""} unless task
      agent = @view.review.author_name
      attempt = "Attempt #{task.round} of #{Agents::Tasks::MAX_ROUNDS}"
      revision = task.result_revision_id.try { |id| @view.revisions.find { |found| found.id == id } }
      absent = task.state == AgentTask::QUEUED ? absence : nil
      text = case task.state
             when AgentTask::QUEUED  then waiting(agent, absent)
             when AgentTask::CLAIMED then task.progress.presence || "#{agent} is working on it."
             when AgentTask::DONE    then revision ? "#{agent} answered with #{revision.label}." : "#{agent} answered."
             else                         gave_up(task, "#{agent} could not do it")
             end
      {
        "state"   => task.state,
        "text"    => text,
        "attempt" => attempt,
        "working" => task.state == AgentTask::CLAIMED,
        "href"    => revision ? "#{base}?rev=#{revision.number}" : "",
        "absent"  => absent.try(&.[0]) || "",
        "seen_at" => absent.try(&.[1]),
      }
    end

    # Why the review's agent is not about to pick up its work: "revoked", "never" or "offline" (with its last
    # call), or nil when it is connected.
    private def absence : {String, Time?}?
      agent = @view.review.agent_id.try { |id| Agent.find_by(id: id) } || return
      return {"revoked", nil} unless agent.active?
      return {"never", nil} unless seen = agent.last_seen_at
      agent.online? ? nil : {"offline", seen}
    end

    private def waiting(agent : String, absent : {String, Time?}?) : String
      Agents::Tasks.waiting(@view.review)
    end

    # Met only because the policy trusted the agent: every line asks for nothing and nobody approved.
    private def trusted_only?(status : Policy::Status) : Bool
      status.trusted? && status.lines.all? { |line| line.need.approvals == 0 } && status.approvals.empty?
    end

    private def line_data(line : Policy::Status::Line)
      need = line.need
      {
        "met"      => line.met?,
        "sentence" => seen(line.sentence),
        "who"      => need.team ? "@#{need.team}" : (line.trusted && need.approvals == 0 ? "Its agent's earned trust" : "Anyone with write access"),
        "short"    => line.trusted && need.approvals == 0 && line.approvers.empty? ? "trusted" : line.met? ? line.names.join(", ") : "#{line.have} of #{need.approvals}",
        "rule"     => need.rule,
        "source"   => need.source == Policy::Need::REPOSITORY ? "#{@view.repository.name}/#{Policy::REPOSITORY_FILE}" : "",
        "unknown"  => line.unknown_team ? "@#{need.team} is not a team of #{@organization.login} on GitHub, so nobody can give this approval yet." : "",
      }
    end

    PROOF_HEADLINES = {
      Proof::BUILDING => "Being proved", Proof::TESTING => "Being proved", Proof::PROVED => "Proved",
      Proof::UNPROVED => "Not proved", Proof::CANCELLED => "Stopped",
    }

    # The proof panel: what the change says proves it, and what CI said on the commits built for the revision
    # being read. Shown when the review declares a proof or the revision has one.
    MODEL_HEADLINES = {"pending" => "Reading", "done" => "Read", "skipped" => "Not sent", "too_large" => "Too large",
                       "refused" => "Declined", "failed" => "Did not finish"}

    # What a model read in the selected revision against the repository's invariants. Shown only where the check
    # ran or is running; it informs and decides nothing.
    private def model_data(base : String, selected : Revision?)
      check = selected.try { |revision| Invariants.of(revision) }
      return {"shown" => false} unless selected && check
      anchors = @view.stored.to_h { |shown| {shown.change.path, shown.anchor} }
      findings = Invariants.findings(check).select { |found| @view.visibility.visible?(@view.repository, found.path.presence) }.map do |found|
        anchor = anchors[found.path]?
        {
          "severity"  => found.severity,
          "high"      => found.severity == "high",
          "invariant" => found.invariant,
          "sentence"  => seen(found.sentence),
          "path"      => found.path,
          "where"     => found.line > 0 ? "#{found.path}:#{found.line}" : found.path,
          "href"      => anchor ? "#{base}?rev=#{selected.number}##{anchor}" : "",
        }
      end
      {
        "shown"    => true,
        "state"    => check.state,
        "headline" => MODEL_HEADLINES[check.state]? || check.state,
        "label"    => selected.label,
        "by"       => check.model || check.provider || "a model",
        "file"     => Invariants::FILE,
        "summary"  => check.summary.try { |text| seen(text) } || "",
        "reason"   => check.reason || "",
        "findings" => findings,
        "left_out" => check.files_left_out > 0 ? "#{check.files_left_out} #{check.files_left_out == 1 ? "file was" : "files were"} not sent: the organization hides #{check.files_left_out == 1 ? "it" : "them"} from some people." : "",
      }
    end

    private def proof_data(selected : Revision?)
      declared = Proofs.declared(@view.review)
      proof = selected.try { |revision| Proofs.of(revision) }
      return {"shown" => false} unless declared || proof
      kind = proof.try(&.kind) || declared.not_nil!.kind
      tests = (proof.try(&.test_paths) || declared.try(&.tests) || [] of String).select { |path| @view.visibility.visible?(@view.repository, path) }
      state = proof.try(&.state) || "none"
      {
        "shown"    => true,
        "state"    => state,
        "headline" => PROOF_HEADLINES[state]? || "Not started",
        "kind"     => kind == Proof::FIX ? "A fix, shown by its tests" : "A refactor: the tests stay as they were",
        "tests"    => tests,
        "reason"   => proof.try { |found| found.reason.try { |text| seen(text) } } || (proof ? "" : "#{selected.try(&.label) || "This revision"} has no proof yet."),
        "sides"    => proof ? proof_sides(proof) : [] of Hash(String, String | Array(Hash(String, String))),
        "repair"   => proof_repair(proof),
      }
    end

    # One row per commit built: what CI must say there, and what it said.
    private def proof_sides(proof : Proof)
      repository = @view.repository
      sides = [] of {String, String?, String}
      sides << {"Without the change", proof.without_sha, Check::FAILED} if proof.fix?
      sides << {"With the change", proof.with_sha, Check::PASSED}
      sides.map do |name, sha, wanted|
        checks = sha ? Landing::Checks.of(repository, sha) : [] of Check
        verdict = sha ? Landing::Checks.verdict(repository, sha) : Landing::Checks::Verdict::None
        said, good = case verdict
                     when Landing::Checks::Verdict::Passed
                       wanted == Check::PASSED ? {"Passed, as it should", "yes"} : {"Passed: it should fail", "no"}
                     when Landing::Checks::Verdict::Failed
                       wanted == Check::FAILED ? {"Failed, as it should", "yes"} : {"Failed", "no"}
                     else
                       {sha ? "Waiting for CI" : "Not built", ""}
                     end
        {
          "name"   => name,
          "said"   => said,
          "good"   => good,
          "sha"    => sha.try(&.[0, 7]) || "",
          "href"   => sha && Hosts.current.is_a?(Hosts::GitHubApp) ? "#{GitHub::WEB_URL}/#{repository.full_name}/commit/#{sha}" : "",
          "checks" => checks.map { |check| {"name" => check.name, "state" => check.state, "summary" => check.summary || ""} },
        }
      end
    end

    # The policy's ask for a proof, drawn like an approval row.
    private def proof_rows(status : Policy::Status)
      return [] of Hash(String, String | Bool) unless line = status.proof_line
      short = case line.proven.state
              when Proof::PROVED                   then "Proved"
              when Proof::BUILDING, Proof::TESTING then "Being proved"
              when nil                             then "None declared"
              else                                      "Not proved"
              end
      [{"met" => line.met?, "sentence" => line.sentence, "who" => "A proof", "short" => short, "rule" => line.rule,
        "source" => "", "unknown" => ""} of String => String | Bool]
    end

    # Said when the person supervising the review's agent approved and a team's rule does not count it.
    private def uncounted(status : Policy::Status) : String
      return "" unless status.lines.any? { |line| line.need.team && !line.need.supervisor_counts }
      supervising = Reviews::Standing.excluded(@view.review)
      approval = status.approvals.find { |given| supervising.includes?(given.github_user_id) } || return ""
      "@#{approval.login} supervises #{@view.review.author_name}, so that approval does not count for a team."
    end

    # People whose approval no rule counts: shown so it is not lost.
    private def others(status : Policy::Status) : String
      counted = status.lines.flat_map(&.approvers).to_set
      status.approvals.map(&.login).reject { |login| counted.includes?(login) }.map { |login| "@#{login}" }.join(", ")
    end

    # "@elena": who supervises the agent that opened the review, or "" for a person's review.
    private def supervisor(review : Review) : String
      review.agent_id.try { |id| Agent.find?(id) }.try { |agent| "@#{agent.supervisor_login}" } || ""
    end

    private def review_data(review : Review)
      repository = @view.repository
      {
        "label"       => review.label,
        "number"      => review.number,
        "title"       => review.title,
        "intent"      => review.intent,
        "why"         => review.why,
        "intent_html" => Markdown.html(review.intent),
        "why_html"    => Markdown.html(review.why),
        "author"      => review.author_name,
        "supervisor"  => supervisor(review),
        "agent"       => review.by_agent?,
        "status"      => review.status,
        "open"        => review.open?,
        "repository"  => repository.full_name,
        "source"      => review.source_ref || "",
        "target"      => review.base_ref,
        "opened_at"   => review.created_at,
        "inbox"       => "/#{@organization.slug}/inbox",
        "repo_filter" => "/#{@organization.slug}/inbox?repository=#{URI.encode_www_form(repository.name)}",
        "closed_by"   => review.closed_by || "",
        "can_close"   => @verdict.can_close?,
        "can_reopen"  => @verdict.can_reopen?,
        "pull"        => review.pull_number || 0,
        "pull_url"    => review.pull_number.try { |number| PullRequests.url(repository, number) } || "",
        "pull_error"  => PullRequests.enabled?(repository) ? (review.pull_error || "") : "",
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
        "resolved"  => revision.head_sha.try { |sha| resolved[sha]? } || "",
      }
    end

    # Which revisions are resolutions made in Vintage, and by whom, by commit.
    private def resolved : Hash(String, String)
      @resolved ||= Conflicts::Draft.resolved(@view.review)
    end

    # The revision switcher: the last few revisions, and "what changed since the one before" for the one shown.
    private def tabs(base : String) : Array(Hash(String, String | Bool))
      tabs = [] of Hash(String, String | Bool)
      selected = @view.selected
      @view.revisions.last(5).each do |revision|
        tabs << {"label" => revision.label, "href" => "#{base}?rev=#{revision.number}#{@tab == Reviews::ShowRequest::OVERVIEW ? "" : "&tab=#{@tab}"}",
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

    # The risk of the revision on screen, as the classifier stored it. Nothing while it is still being read.
    private def risk_data(selected : Revision?, findings : Array(Intent::Finding))
      return {"key" => "", "label" => "", "note" => ""} unless selected && selected.ready? && selected.risk
      risk = Semantic::Risk.from(selected.risk)
      {"key" => risk.key, "label" => "#{risk.label} risk#{findings.empty? ? "" : " · Mismatch"}", "note" => @view.hidden > 0 ? "" : (selected.note || "")}
    end

    # The file list, under one heading per risk.
    private def groups(files)
      {"high" => "Read closely", "medium" => "Logic", "low" => "Mechanical"}.compact_map do |key, title|
        members = files.select { |file| file["risk"] == key }
        members.empty? ? nil : {"title" => title, "key" => key, "files" => members}
      end
    end

    # The claims in the author's order, each with where it points: at a line this revision changes, at one outside its
    # diff (with the lines to peek at, where Git has them), or at no line.
    private def claims_data(base : String, selected : Revision?)
      rows = @view.claims.map { |checked| claim_data(checked, base, selected) }
      {
        "any"     => !rows.empty?,
        "all"     => rows,
        "outside" => rows.any? { |row| row["kind"] == "outside" },
      }
    end

    private def claim_data(checked : Reviews::Claims::Checked, base : String, selected : Revision?)
      claim = checked.claim
      anchor = checked.anchor
      where = claim.path.try { |path| claim.line ? "#{File.basename(path)}:#{claim.line}" : File.basename(path) } || ""
      peek = @view.peeks.find { |found| found.position == claim.position }
      {
        "body"    => claim.body,
        "where"   => where,
        "path"    => claim.path || "",
        "in_diff" => !anchor.nil?,
        "kind"    => kind = anchor ? "changed" : (claim.path ? "outside" : "unanchored"),
        "pill"    => {"changed" => "In diff", "outside" => "Outside diff", "unanchored" => "Unanchored"}[kind],
        "href"    => anchor && selected ? "#{base}?rev=#{selected.number}##{anchor}" : "",
        "peek"    => peek ? "#peek-#{peek.position}" : "",
      }
    end

    # One drawer of lines a claim points at outside the diff.
    private def peek_data(found : Reviews::Peek::Found)
      claim = @view.claims.find { |checked| checked.claim.position == found.position }.try(&.claim)
      {
        "id"    => "peek-#{found.position}",
        "where" => "#{File.basename(found.path)}:#{found.line}",
        "full"  => "#{found.path}:#{found.line}",
        "body"  => claim.try(&.body) || "",
        "html"  => Reviews::DiffHtml.context(found.lines, "peek-#{found.position}", found.line, Reviews::Syntax.language(found.path)),
      }
    end

    # The drawers for files this revision does not change, or does not show on this page.
    private def elsewhere_data
      shown = @view.files.map(&.anchor).to_set
      @view.peeks.reject { |found| found.anchor.try { |anchor| shown.includes?(anchor) } }.map { |found| peek_data(found) }
    end

    # The strip above the diff: how carefully to read, and what to check before approving.
    private def posture_data(base : String, selected : Revision?, findings : Array(Intent::Finding))
      outside = @view.claims.select { |checked| checked.anchor.nil? && checked.claim.path }.map(&.claim)
      checks = @view.comparing? ? [] of Reviews::Posture::Check : Reviews::Posture.checks(findings, outside)
      return {"shown" => false} if checks.empty? || selected.nil?
      anchors = @view.files.to_h { |shown| {shown.change.path, shown.anchor} }
      rows = checks.map_with_index do |check, index|
        href, where = case check.kind
                      when Reviews::Posture::FINDING
                        path = check.path.not_nil!
                        {anchors[path]?.try { |anchor| "##{anchor}" } || "", File.basename(path)}
                      when Reviews::Posture::OUTSIDE
                        peek = @view.peeks.find { |found| found.position == check.position }
                        {peek ? "#peek-#{peek.position}" : "", check.line ? "#{File.basename(check.path.not_nil!)}:#{check.line}" : File.basename(check.path.not_nil!)}
                      else
                        {"#mismatch", "The mismatch"}
                      end
        {"id" => "check-#{index + 1}", "sentence" => check.sentence, "href" => href, "where" => where, "peek" => href.starts_with?("#peek-")}
      end
      risk = selected.risk ? Semantic::Risk.from(selected.risk) : Semantic::Risk::Medium
      {
        "shown"   => true,
        "key"     => "#{@view.review.label}-#{selected.label}",
        "level"   => Reviews::Posture.level(risk, findings.size),
        "summary" => Reviews::Posture.summary(findings.size, outside.size),
        "checks"  => rows,
      }
    end

    # What the intent check found the selected revision does beyond what the review says. Shown only for a revision
    # that was read and checked.
    private def intent_data(base : String, selected : Revision?, found : Array(Intent::Finding))
      return {"shown" => false} unless selected && selected.ready? && selected.intent_checked == Intent::VERSION
      anchors = @view.stored.to_h { |shown| {shown.change.path, shown.anchor} }
      findings = found.map do |finding|
        anchor = anchors[finding.path]?
        {
          "path"     => finding.path,
          "label"    => Semantic::Tag.label(finding.tag),
          "high"     => Semantic::Tag.risk(finding.tag).high?,
          "sentence" => finding.sentence,
          "href"     => anchor ? "#{base}?rev=#{selected.number}##{anchor}" : "",
        }
      end
      {"shown" => true, "label" => selected.label, "findings" => findings, "instruction" => instruction(selected, found), "sent" => sent_data(selected, found)}
    end

    # The banner's instruction, when the agent already has it and has not answered: when, and where.
    private def sent_data(selected : Revision, found : Array(Intent::Finding))
      text = instruction(selected, found)
      task = text.empty? ? nil : Agents::Tasks.repeat(@view.review, text)
      return {"shown" => false, "ago" => "", "href" => ""} unless task
      {"shown" => true, "ago" => Glance.ago(task.created_at), "href" => task.thread_id.try { |id| "#thread-#{id}" } || "#threads"}
    end

    # What the banner's button tells the review's agent: the findings, and the two ways out.
    private def instruction(selected : Revision, found : Array(Intent::Finding)) : String
      return "" if found.empty?
      "#{selected.label} does more than this review says. #{found.first(5).map(&.sentence).join(" ")} " \
      "Either update the title, the intent and the claims so they say what the change does, or take out what goes beyond them."
    end

    # What a file's change is, in two words: its mechanical tag, or its riskiest one.
    private def kind(shown : Reviews::Workspace::Shown) : String
      tag = shown.tags.first? || return ""
      tag == Semantic::Tag::LOGIC ? "" : Semantic::Tag.label(tag)
    end

    # Why a file is where it is in the list, said only when there is more to it than its risk group:
    # "Logic · beyond the description · 1 line outside the diff".
    private def why(shown : Reviews::Workspace::Shown, finding : Intent::Finding?, outside : Int32) : String
      return "" unless finding || outside > 0
      parts = [] of String
      tag = finding.try(&.tag) || shown.tags.first?
      parts << Semantic::Tag.label(tag) if tag
      parts << "beyond the description" if finding
      parts << "#{outside} #{outside == 1 ? "line" : "lines"} outside the diff" if outside > 0
      parts.join(" · ")
    end

    # The Unified | Split switch: the page as it is, in the other layout.
    private def layout_data(base : String, selected : Revision?)
      query = [] of String
      @view.from.try { |from| query << "from=#{from.number}" }
      query << "rev=#{selected.number}" if selected
      @view.files.first?.try(&.id).try { |id| query << "file=#{id}" } if @view.focused?
      here = query.empty? ? "" : "#{query.join("&")}&"
      {
        "split"   => @reading.split,
        "unified" => "#{base}?#{here}view=unified#files",
        "side"    => "#{base}?#{here}view=split#files",
      }
    end

    # Blame is offered for a drawn file of one revision that has earlier lines.
    private def blame_href(shown : Reviews::Workspace::Shown, base : String, selected : Revision?) : String
      id = shown.id
      return "" unless id && selected && shown.drawn && !@view.comparing? && Reviews::Blame.offered?(shown.change)
      return "#{base}?rev=#{selected.number}#{@view.focused? ? "&file=#{id}" : ""}##{shown.anchor}" if @reading.blame_file == id
      "#{base}?rev=#{selected.number}#{@view.focused? ? "&file=#{id}" : ""}&blame=#{id}##{shown.anchor}"
    end

    private def file_data(shown : Reviews::Workspace::Shown, base : String, selected : Revision?, stepper : Reviews::DiffHtml::Stepper,
                          findings : Array(Intent::Finding))
      change = shown.change
      slash = change.path.rindex('/')
      finding = findings.find { |found| found.path == change.path }
      peeks = @view.peeks.select { |found| found.anchor == shown.anchor }
      blame = shown.id && shown.id == @reading.blame_file ? @reading.blame : nil
      lines = blame.try { |result| result.lines.empty? ? nil : result.lines }
      language = Reviews::Syntax.language(change.path)
      {
        "blame"      => blame_href(shown, base, selected),
        "blamed"     => !blame.nil?,
        "blame_note" => blame.try(&.refusal) || "",
        "anchor"     => shown.anchor,
        "path"       => change.path,
        "dir"        => slash ? change.path[0..slash] : "",
        "name"       => slash ? change.path[(slash + 1)..] : change.path,
        "old_path"   => change.old_path || "",
        "change"     => CHANGES[change.change]? || "",
        "additions"  => change.additions,
        "deletions"  => change.deletions,
        "binary"     => change.binary,
        "too_large"  => change.too_large,
        "empty"      => change.hunks.empty?,
        "drawn"      => shown.drawn,
        "alone"      => shown.id && selected ? "#{base}?rev=#{selected.number}&file=#{shown.id}" : "",
        "html"       => shown.drawn ? Reviews::DiffHtml.hunks(change.hunks, shown.anchor, stepper, language, @reading.split, lines, claimed(shown)) : "",
        "risk"       => shown.risk.key,
        "collapsed"  => shown.collapsed,
        "kind"       => kind(shown),
        "flag"       => !finding.nil?,
        "why"        => why(shown, finding, peeks.size),
        "peeks"      => peeks.map { |found| peek_data(found) },
        "digest"     => Reviews::Viewed.digest(change, selected),
      }
    end

    # What the author claims about lines of this file's diff, by line. The claims were checked against the
    # selected revision's own diff, so a comparison of two revisions shows none.
    private def claimed(shown : Reviews::Workspace::Shown) : Hash(Int32, Array(String))?
      return if @view.comparing?
      claims = {} of Int32 => Array(String)
      @view.claims.each do |checked|
        line = checked.claim.line
        next unless line && checked.anchor == "#{shown.anchor}-R#{line}"
        (claims[line] ||= [] of String) << checked.claim.body
      end
      claims.empty? ? nil : claims
    end
  end
end
