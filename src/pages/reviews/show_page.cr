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
                   @messages : Hash(String, String), @agents : Agents::ReviewPanel? = nil)
    end

    def render_html : String
      review = @view.review
      selected = @view.selected
      base = "/#{@organization.slug}/reviews/#{review.number}"
      stepper = @view.stepper
      files = @view.files.map { |shown| file_data(shown, base, selected, stepper) }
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
        "files"      => files,
        "groups"     => groups(files),
        "risk"       => risk_data(selected),
        "stepper"    => {"total" => stepper.total, "word" => stepper.word.downcase},
        "claims"     => @view.claims.map { |checked| claim_data(checked, base, selected) },
        "intent"     => intent_data(base, selected),
        "approval"   => approval_data(base, selected),
        "landing"    => landing_data(base),
        "agents"     => agents_data(base),
        "proof"      => proof_data(selected),
        "threads"    => threads_data(base, selected),
        "live"       => live_data(base, selected),
        "totals"     => {"files" => @view.files.size, "additions" => @view.additions, "deletions" => @view.deletions},
      })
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
        "problems"  => status.requirements.problems,
        "others"    => others(status),
        "mine"      => @verdict.mine?,
        "can"       => @verdict.can_approve? && !elsewhere,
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
    private def landing_data(base : String)
      standing = @landing.standing
      {
        "shown"      => @landing.shown?,
        "state"      => standing.state,
        "headline"   => @landing.headline,
        "sentence"   => standing.sentence,
        "checks"     => standing.checks.map { |check| {"name" => check.name, "state" => check.state, "summary" => check.summary || ""} },
        "repair"     => repair_text,
        "can"        => @landing.can_request?,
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
      else                         "#{agent} could not repair it: #{task.failure.presence || "no reason given"}."
      end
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
      {
        "items"     => entries,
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
        "comments"     => entry.comments.map { |comment| comment_data(comment) },
        "task"         => task_data(entry, base),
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

    private def comment_data(comment : Comment)
      {
        "author"      => comment.author_name,
        "agent"       => comment.by_agent?,
        "reviewer"    => comment.by_agent? && !comment.agent_id.nil? && comment.agent_id != @view.review.agent_id,
        "at"          => comment.created_at,
        "ago"         => Glance.ago(comment.created_at),
        "iso"         => comment.created_at.try(&.to_rfc3339) || "",
        "initials"    => Glance.initials(comment.author_name),
        "body"        => comment.body,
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
             else                         "#{agent} could not do it: #{task.failure.presence || "no reason given"}."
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
      case absent.try(&.[0])
      when "revoked" then "#{agent} cannot pick this up: its token was revoked. An owner gives it a new one under Settings, Agents."
      when "never"   then "#{agent} has not connected yet. It picks this up when it does."
      when "offline" then "#{agent} is offline. It picks this up when it connects."
      else                "Waiting for #{agent} to pick this up."
      end
    end

    # Met only because the policy trusted the agent: every line asks for nothing and nobody approved.
    private def trusted_only?(status : Policy::Status) : Bool
      status.trusted? && status.lines.all? { |line| line.need.approvals == 0 } && status.approvals.empty?
    end

    private def line_data(line : Policy::Status::Line)
      need = line.need
      {
        "met"      => line.met?,
        "sentence" => line.sentence,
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
    private def proof_data(selected : Revision?)
      declared = Proofs.declared(@view.review)
      proof = selected.try { |revision| Proofs.of(revision) }
      return {"shown" => false} unless declared || proof
      kind = proof.try(&.kind) || declared.not_nil!.kind
      tests = proof.try(&.test_paths) || declared.try(&.tests) || [] of String
      state = proof.try(&.state) || "none"
      {
        "shown"    => true,
        "state"    => state,
        "headline" => PROOF_HEADLINES[state]? || "Not started",
        "kind"     => kind == Proof::FIX ? "A fix, shown by its tests" : "A refactor: the tests stay as they were",
        "tests"    => tests,
        "reason"   => proof.try(&.reason) || (proof ? "" : "#{selected.try(&.label) || "This revision"} has no proof yet."),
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

    # The risk of the revision on screen, as the classifier stored it. Nothing while it is still being read.
    private def risk_data(selected : Revision?)
      return {"key" => "", "label" => "", "note" => ""} unless selected && selected.ready? && selected.risk
      risk = Semantic::Risk.from(selected.risk)
      {"key" => risk.key, "label" => "#{risk.label} risk", "note" => selected.note || ""}
    end

    # The file list, under one heading per risk.
    private def groups(files)
      {"high" => "Read closely", "medium" => "Logic", "low" => "Mechanical"}.compact_map do |key, title|
        members = files.select { |file| file["risk"] == key }
        members.empty? ? nil : {"title" => title, "key" => key, "files" => members}
      end
    end

    private def claim_data(checked : Reviews::Claims::Checked, base : String, selected : Revision?)
      claim = checked.claim
      anchor = checked.anchor
      where = claim.path.try { |path| claim.line ? "#{File.basename(path)}:#{claim.line}" : File.basename(path) } || ""
      {
        "body"    => claim.body,
        "where"   => where,
        "path"    => claim.path || "",
        "in_diff" => !anchor.nil?,
        "href"    => anchor && selected ? "#{base}?rev=#{selected.number}##{anchor}" : "",
      }
    end

    # What the intent check found the selected revision does beyond what the review says. Shown only for a revision
    # that was read and checked.
    private def intent_data(base : String, selected : Revision?)
      return {"shown" => false} unless selected && selected.ready? && selected.intent_checked == Intent::VERSION
      anchors = @view.stored.to_h { |shown| {shown.change.path, shown.anchor} }
      findings = Intent.findings(selected).map do |finding|
        anchor = anchors[finding.path]?
        {
          "path"     => finding.path,
          "label"    => Semantic::Tag.label(finding.tag),
          "high"     => Semantic::Tag.risk(finding.tag).high?,
          "sentence" => finding.sentence,
          "href"     => anchor ? "#{base}?rev=#{selected.number}##{anchor}" : "",
        }
      end
      {"shown" => true, "label" => selected.label, "findings" => findings}
    end

    # What a file's change is, in two words: its mechanical tag, or its riskiest one.
    private def kind(shown : Reviews::Workspace::Shown) : String
      tag = shown.tags.first? || return ""
      tag == Semantic::Tag::LOGIC ? "" : Semantic::Tag.label(tag)
    end

    private def file_data(shown : Reviews::Workspace::Shown, base : String, selected : Revision?, stepper : Reviews::DiffHtml::Stepper)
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
        "html"      => shown.drawn ? Reviews::DiffHtml.hunks(change.hunks, shown.anchor, stepper, Reviews::Syntax.language(change.path)) : "",
        "risk"      => shown.risk.key,
        "collapsed" => shown.collapsed,
        "kind"      => kind(shown),
      }
    end
  end
end
