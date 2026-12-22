module Vintage
  module Agents
    # Everything a connected agent can do, for one agent. The MCP tools and the REST API both end here, so
    # they cannot drift apart. An agent reads the reviews of the repositories it was given and changes only
    # the reviews it opened. It cannot approve; asked to review someone else's review (`Reviewers`), it opens threads
    # on it and gives a verdict, which counts only where the policy says `agent_review`.
    class Operations
      getter agent : Agent
      @organization : Organization?
      @visibility : Repositories::Visibility?

      def initialize(@agent : Agent)
      end

      def repositories : Views::Repositories
        Views::Repositories.new(Registry.repositories(agent).map do |repository|
          Views::RepositoryInfo.new(repository.full_name, repository.default_branch, repository.landing_enabled)
        end)
      end

      # Opens a review (`review` nil) or adds a revision to one of the agent's own. `answers` are the tasks
      # the new revision is the answer to. With a revision, a title, intent, reason or claims that are given
      # replace the review's: an instruction can change what the change does.
      def submit(repository : String = "", head : String = "", title : String = "", intent : String = "",
                 why : String = "", claims : Array(Reviews::Claims::Input) = [] of Reviews::Claims::Input,
                 base : String = "", review : Int32? = nil, answers : Array(Int64) = [] of Int64,
                 proof : Proofs::Change = Proofs::Change.keep, batch : Int64? = nil) : Views::Submitted
        if number = review
          target, _ = own_review!(number)
          tasks = answers.uniq.map { |id| own_task!(id, target).as(AgentTask) }
          tasks = (tasks + batch_tasks!(batch, target)).uniq(&.id) if batch
          described = Reviews::Submit.describes?(target, title, intent, why, claims)
          # Stored first, so the revision's proof (which reading the diff may start) is the one asked for now.
          before = Proofs.declared(target)
          Proofs.declare(target, proof.declaration) if proof.given
          result = begin
            Reviews::Submit.new.revise(target, author, head, title, intent, why, claims)
          rescue refused : Reviews::Refused
            Proofs.declare(target, before) if proof.given
            raise refused
          end
          proved = prove(result, Proofs::Change.keep)
          tasks.each { |task| Tasks.finish(task, result.revision) }
          submitted(result, "#{added(result, target, described)}. Vintage is reading the diff#{proved}.", tasks)
        else
          raise Refused.new("`answers` and `batch` need `review`: a task is answered with a new revision of its review") unless answers.empty? && batch.nil?
          chosen = repository!(repository)
          result = Reviews::Submit.new.open(chosen, author, title, head, base, intent, why, claims)
          proved = prove(result, proof)
          submitted(result, "Opened #{result.review.label}. Vintage is reading the diff#{proved}.", [] of AgentTask)
        end
      rescue ex : Reviews::Refused
        raise Refused.new(ex.message)
      end

      def feedback(number : Int32) : Views::Feedback
        review, repository = review!(number)
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        latest = revisions.last?
        Views::Feedback.new(review.label, review.number, review.title, review.status, repository.full_name,
          review.base_ref, review.source_ref, review.author_name, url(review),
          latest.try { |revision| revision_info(revision) }, policy(review, repository, revisions), landing(review, repository), threads(review, repository),
          review.pull_number.try { |pull| PullRequests.url(repository, pull) }, proof_info(review, latest), trust_info(review, latest),
          verdicts(review, revisions), intent_info(review, repository, revisions), model_info(review, repository, revisions))
      end

      private def model_info(review : Review, repository : Repository, revisions : Array(Revision)) : Views::ModelCheckInfo?
        target = Reviews::Standing.target(revisions) || return
        check = Invariants.of(target) || return
        sight = visibility.on(review)
        findings = Invariants.findings(check).select { |found| sight.visible?(repository, found.path.presence) }
          .map { |found| Views::ModelFinding.new(found.invariant, found.path, found.line, found.severity, sight.scrub(repository, found.sentence)) }
        Views::ModelCheckInfo.new(target.label, check.state, check.reason, check.model,
          check.summary.try { |text| sight.scrub(repository, text) }, findings)
      end

      private def intent_info(review : Review, repository : Repository, revisions : Array(Revision)) : Views::IntentInfo?
        target = Reviews::Standing.target(revisions) || return
        sight = visibility.on(review)
        findings = Intent.refresh(target, review).select { |found| sight.visible?(repository, found.path) }
          .map { |found| Views::FindingInfo.new(found.path, found.tag, found.sentence) }
        Views::IntentInfo.new(target.label, target.intent_checked == Intent::VERSION, findings)
      end

      private def verdicts(review : Review, revisions : Array(Revision)) : Array(Views::VerdictInfo)
        found = AgentVerdict.where(review_id: review.id.not_nil!).order(id: :asc).all
        return [] of Views::VerdictInfo if found.empty?
        names = Agent.where(id: found.map(&.agent_id).uniq).all.to_h { |reviewer| {reviewer.id.not_nil!, reviewer.name} }
        numbers = revisions.to_h { |revision| {revision.id.not_nil!, revision.number} }
        counted = Reviews::Standing.target(revisions).try { |revision| Reviews::Standing.of(organization, revision) }
          .try(&.counted_agents) || [] of String
        target = Reviews::Standing.target(revisions).try(&.id)
        found.map do |verdict|
          name = names[verdict.agent_id]? || "agent"
          Views::VerdictInfo.new(name, verdict.verdict, numbers[verdict.revision_id]? || 0, verdict.summary,
            verdict.revision_id == target && counted.includes?(name), verdict.updated_at || verdict.created_at)
        end
      end

      DIFF_LINES = 4_000

      # Code search in the agent's repositories: the default branch, or with `review` that review's repository
      # as its latest read revision leaves it. Files hidden from the agent's supervisor are left out.
      def search(text : String, repository : String = "", path : String = "", review : Int32? = nil,
                 regex : Bool = false, match_case : Bool = false, word : Bool = false) : Views::Search
        query = Vintage::Search::Query.new(text.strip, regex, match_case, word, path.strip)
        Vintage::Search::Code.refusal(query).try { |reason| raise Refused.new(reason) }
        targets = if review
                    found, home = review!(review)
                    head = Revision.where(review_id: found.id.not_nil!).order(number: :desc).all.find(&.ready?).try(&.head_sha)
                    raise Refused.new("#{found.label}'s latest revision has not been read yet. Try again shortly.") unless head
                    [Vintage::Search::Target.new(home, head)]
                  elsif repository.strip.empty?
                    Registry.repositories(agent).map { |given| Vintage::Search::Target.new(given) }
                  else
                    [Vintage::Search::Target.new(repository!(repository))]
                  end
        Vintage::Search::Code.wait("agent:#{agent.id}").try { |seconds| raise Refused.new("That is a lot of searches. Try again in #{seconds} seconds.") }
        answer = Vintage::Search::Code.run(query, targets, visibility)
        raise Refused.new(answer.refusal) unless answer.refusal.empty?
        Views::Search.new(query.text, answer.matches, answer.results.map do |result|
          Views::SearchRepository.new(result.repository.full_name, result.sha, result.matches, result.cut,
            result.problem.empty? ? nil : result.problem,
            result.files.map { |file| Views::SearchFile.new(file.path, file.lines.map { |line| Views::SearchLine.new(line.number, line.text, line.match) }) })
        end, answer.left_out)
      end

      # The diff of the revision approvals and verdicts are given to, for any agent that may read the review.
      def diff(number : Int32, path : String = "") : Views::Diff
        review, repository = review!(number)
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        target = Reviews::Standing.target(revisions) || raise Refused.new("#{review.label}'s latest revision has not been read yet. Try again shortly.")
        scope = RevisionFile.where(revision_id: target.id.not_nil!)
        wanted = path.strip
        scope = scope.where(path: wanted) unless wanted.empty?
        records = scope.order(position: :asc).all
        # A hidden file is answered like one that is not there.
        sight = visibility.on(review)
        all = records.size
        records = records.select { |record| sight.visible?(repository, record.path, record.old_path) }
        hidden = all - records.size
        raise Missing.new("#{wanted} is not a file of #{review.label}'s #{target.label}") if records.empty? && !wanted.empty?
        files = [] of Views::DiffFile
        left_out = [] of String
        shown = 0
        records.each do |record|
          change = record.to_change
          size = change.hunks.sum(&.lines.size)
          if shown > 0 && shown + size > DIFF_LINES
            left_out << record.path
            next
          end
          shown += size
          hunks = change.hunks.map do |hunk|
            lines = hunk.lines.map { |line| Views::DiffLine.new(line.kind.sign, line.old_no, line.new_no, line.text) }
            Views::DiffHunk.new(hunk.old_start, hunk.new_start, hunk.section, hunk.tags, lines)
          end
          files << Views::DiffFile.new(record.path, record.old_path, record.change, record.risk, Semantic::Tag.split(record.tags),
            record.additions, record.deletions, record.is_binary, record.too_large, hunks)
        end
        Views::Diff.new(review.label, target.number, target.head_sha || "", target.base_sha, target.risk, files,
          !left_out.empty? || target.truncated, left_out, hidden)
      end

      # What keeps the review from merging, for any agent that may read it.
      def conflicts(number : Int32) : Views::Conflicts
        review, repository = review!(number)
        reading = Vintage::Conflicts::Reading.new(review, repository, visibility)
        raise Refused.new(reading.problem) unless reading.problem.empty?
        sight = visibility.on(review)
        left_out = [] of String
        shown = 0
        files = reading.files.compact_map do |file|
          size = file.merged.regions.sum { |region| {region.before, region.main, region.change}.sum(&.lines.size) }
          if shown > 0 && shown + size > DIFF_LINES
            left_out << file.merged.path
            next
          end
          shown += size
          found = file.merged.regions.zip(file.evidence).map { |region, evidence| conflict(review, repository, sight, file.merged.path, region, evidence) }
          Views::ConflictFile.new(file.merged.path, file.merged.refusal.presence, found)
        end
        Views::Conflicts.new(review.label, review.base_ref, reading.clean?, reading.head, reading.target, files, left_out, reading.hidden)
      end

      private def conflict(review : Review, repository : Repository, sight : Repositories::Visibility, path : String,
                           region : Vintage::Conflicts::Region, evidence : Vintage::Conflicts::Evidence::Found) : Views::ConflictInfo
        sources = evidence.sources.map do |source|
          landed = source.review
          Views::ConflictSource.new(source.sha, landed ? landed.author_name : source.author,
            sight.scrub(repository, landed ? landed.title : source.summary), landed.try(&.label),
            landed.try(&.intent).try { |text| sight.scrub(repository, text) }, landed.try(&.why).try { |text| sight.scrub(repository, text) })
        end
        rule = Vintage::Conflicts::Rules.for(path, region, review.base_ref)
        hint = rule.try { |found| "Keep #{found.choice == Vintage::Conflicts::Answer::MAIN ? "the target branch's" : "the change's"} lines: #{found.reason}." }
        Views::ConflictInfo.new(region.before, region.main, region.change, region.main_start, region.change_start, sources, evidence.exact, hint)
      end

      # A thread on a line of the review's diff, by an agent reviewing it.
      def open_thread(number : Int32, body : String, path : String? = nil, line : Int32? = nil,
                      side : String = ReviewThread::NEW_SIDE) : Views::Opened
        review, repository = review!(number)
        review_task!(review)
        unless visibility.on(review).visible?(repository, path.try(&.strip.presence))
          raise Refused.new("#{path} is not a file of #{review.label} you can open a thread on.")
        end
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        target = Reviews::Standing.target(revisions) || raise Refused.new("#{review.label}'s latest revision has not been read yet.")
        thread = Threads::Open.new.call(review, target, author, body, path.try(&.strip.presence), side, line)
        Views::Opened.new(true, thread.id.not_nil!, "Opened thread #{thread.id} on #{target.label}. Give your verdict when you have read the whole diff.")
      rescue ex : Threads::Refused
        raise Refused.new(ex.message)
      end

      # The reviewer's verdict on the revision it read (`head`). `changes` on an agent's review hands each open
      # thread the reviewer opened on that revision to the author as an instruction.
      def give_verdict(number : Int32, verdict : String, summary : String, head : String, task_id : Int64? = nil) : Views::Done
        review, _ = review!(number)
        task = review_task!(review, task_id)
        if refused = Reviewers.refusal(review, agent)
          raise Refused.new(refused)
        end
        verdict = verdict.strip.downcase
        raise Refused.new("`verdict` is one of #{AgentVerdict::ALL.join(", ")}") unless AgentVerdict::ALL.includes?(verdict)
        text = summary.gsub("\r\n", "\n").strip
        raise Refused.new("Say in `summary` what you found, in a few sentences") if text.empty?
        raise Refused.new("Keep `summary` under #{AgentVerdict::SUMMARY_MAX} characters") if text.size > AgentVerdict::SUMMARY_MAX
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        target = Reviews::Standing.target(revisions) || raise Refused.new("#{review.label}'s latest revision has not been read yet.")
        sha = target.head_sha || ""
        given = head.strip.downcase
        unless Git.sha?(given) && sha.starts_with?(given)
          raise Refused.new("#{review.label} is now at #{target.label} (#{sha[0, 12]}), not #{given.empty? ? "the commit you name" : given[0, 12]}. Read its diff again and give your verdict on it.")
        end

        stored = AgentVerdict.find_by(revision_id: target.id.not_nil!, agent_id: agent.id.not_nil!) ||
                 AgentVerdict.new(review.organization_id, review.id.not_nil!, target.id.not_nil!, agent.id.not_nil!, verdict, text)
        stored.verdict = verdict
        stored.summary = text
        stored.task_id = task.id
        stored.save!
        Tasks.finish(task, target)
        review.touch
        # An approval may change what the policy says, which a mirrored pull request shows (`PullRequests::KINDS`).
        Live.review(review, verdict == AgentVerdict::APPROVE ? "approval" : "verdict")
        handed = verdict == AgentVerdict::CHANGES ? instruct_author(review, target) : 0
        Notify.agent_reviewed(review, stored, agent, task)
        if verdict == AgentVerdict::APPROVE
          Notify.approved(review, target)
          Landing::Queue.consider(review)
        end
        Views::Done.new(true, verdict_message(review, target, verdict, handed))
      end

      private def verdict_message(review : Review, target : Revision, verdict : String, handed : Int32) : String
        case verdict
        when AgentVerdict::APPROVE
          counted = Reviews::Standing.of(organization, target).try(&.counted_agents.includes?(agent.name)) || false
          "Recorded your approval of #{target.label}. #{counted ? "It counts for the policy." : "It is shown to the reviewers; the policy does not count it for this change."}"
        when AgentVerdict::CHANGES
          handed > 0 ? "Recorded. #{handed} of your threads went to #{review.author_name} as instructions." : "Recorded. The people on #{review.label} see what you asked for."
        else
          "Recorded your comment on #{target.label}."
        end
      end

      # Each open thread this reviewer opened on `target` becomes an instruction for the review's agent, where it
      # can take one more. Returns how many did.
      private def instruct_author(review : Review, target : Revision) : Int32
        return 0 unless review.by_agent? && review.agent_id
        threads = ReviewThread.where(review_id: review.id.not_nil!, revision_id: target.id.not_nil!, agent_id: agent.id.not_nil!,
          state: ReviewThread::OPEN).order(id: :asc).all
        handed = 0
        threads.each do |thread|
          next if Tasks.refusal(review, thread, true)
          comment = Comment.where(thread_id: thread.id.not_nil!).order(id: :asc).first? || next
          comment.instruction = true
          comment.save!
          Tasks.request(review, thread, comment)
          handed += 1
        end
        review.agent_id.try { |author| Live.work(author) } if handed > 0
        handed
      end

      # The live review task this agent holds on `review` (the one named, when `id` is given).
      private def review_task!(review : Review, id : Int64? = nil) : AgentTask
        if id
          task = AgentTask.find?(id)
          raise Missing.new("There is no task #{id} for you") unless task && task.agent_id == agent.id
          raise Refused.new("Task #{id} is not a review of #{review.label}") unless task.review? && task.review_id == review.id
          raise Refused.new("Task #{id} is already #{task.state}") unless task.live?
          return task
        end
        AgentTask.where(review_id: review.id.not_nil!, agent_id: agent.id.not_nil!, kind: AgentTask::REVIEW,
          state: [AgentTask::QUEUED, AgentTask::CLAIMED]).order(id: :asc).first? ||
          raise Refused.new("Nobody asked you to review #{review.label}. A person asks on the review page, or the policy does.")
      end

      private def trust_info(review : Review, latest : Revision?) : Views::TrustInfo?
        agent = review.agent_id || return
        offer = Trust.offer(organization) || return
        needed = offer.trust.not_nil!.after
        record = Trust.of(agent)
        applies = latest.try { |revision| Reviews::Standing.of(organization, revision) }.try(&.trusted?) || false
        Views::TrustInfo.new(offer.name, record.earned, needed, record.trusted?(needed), applies)
      end

      private def proof_info(review : Review, latest : Revision?) : Views::ProofInfo?
        declaration = Proofs.declared(review) || return
        found = latest.try { |revision| Proofs.of(revision) }
        Views::ProofInfo.new(declaration.kind, declaration.tests, found.try(&.state), found.try(&.reason))
      end

      # The next instruction for the agent, waiting up to `wait` for one.
      def work(wait : Time::Span = Time::Span.zero) : Views::Work
        found = Waiting.next(agent, wait)
        return Views::Work.new(nil, "Nothing to do right now. Call again to keep waiting.") unless found
        task, resumed = found
        info = task_info(task, resumed)
        note = resumed ? "You already hold this task. Finish it before asking for more." : "Claimed for you."
        ways = if task.review?
                 "Read the diff (vintage_get_review_diff), open a thread (vintage_open_thread) on each line that should change, then give your verdict (vintage_give_verdict) with the head you read. You cannot change this review; report that you cannot if you cannot review it."
               elsif task.thread_id
                 "Answer with a new revision (`answers`), or reply in the thread with `finish_task`, or report that you cannot."
               else
                 "Answer with a new revision (`answers`), or report that you cannot."
               end
        together = Tasks.batch(task)
        if task.batch_id && together.size > 1
          return Views::Work.new(info, "#{resumed ? "You already hold this batch. Finish it before asking for more." : "Claimed for you."} " \
                                       "#{together.size} comments came together: read `batch`, make every change, and answer with ONE new revision (`batch: #{task.batch_id}`). " \
                                       "Report that you cannot on the task of a comment you cannot do.", batch_info(task, together))
        end
        Views::Work.new(info, "#{note} #{ways}")
      end

      # Deletes a comment the agent wrote.
      def delete_comment(comment_id : Int64) : Views::Done
        comment = Comment.find?(comment_id)
        review = comment.try { |found| Review.find?(found.review_id) }
        raise Missing.new("There is no comment #{comment_id} for you") unless comment && review && review.organization_id == agent.organization_id
        raise Refused.new("You can delete only comments you wrote") unless comment.agent_id == agent.id
        gone = Threads::Delete.new.call(review, comment, author.name)
        Views::Done.new(true, gone ? "Deleted, and its thread with it." : "Deleted. The thread keeps a line saying so.")
      rescue ex : Threads::Refused
        raise Refused.new(ex.message)
      end

      private def batch_tasks!(id : Int64, review : Review) : Array(AgentTask)
        found = AgentTask.where(batch_id: id, agent_id: agent.id.not_nil!, review_id: review.id.not_nil!).all.select(&.live?)
        raise Missing.new("There is no open batch #{id} on #{review.label} for you") if found.empty?
        found
      end

      private def batch_info(first : AgentTask, tasks : Array(AgentTask)) : Views::Batch
        review = Review.find!(first.review_id)
        repository = Repository.find!(review.repository_id)
        batch = ReviewBatch.find!(first.batch_id.not_nil!)
        latest = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first
        threads = ReviewThread.where(id: tasks.compact_map(&.thread_id)).all.index_by(&.id)
        sight = visibility.on(review)
        files = {} of String => Array(Views::BatchComment)
        general = [] of Views::BatchNote
        tasks.each do |task|
          thread = task.thread_id.try { |id| threads[id]? }
          path, line = thread.try(&.path), thread.try(&.line)
          if thread && path && line && sight.visible?(repository, path)
            context = Threads::Place.context(thread.revision_id, path, thread.side, line)
            (files[path] ||= [] of Views::BatchComment) << Views::BatchComment.new(task.id.not_nil!, thread.id, line, thread.side, context, task.instruction)
          else
            general << Views::BatchNote.new(task.id.not_nil!, task.thread_id, task.instruction)
          end
        end
        listed = files.keys.sort!.map { |path| Views::BatchFile.new(path, files[path].sort_by! { |comment| comment.line || 0 }) }
        Views::Batch.new(batch.id.not_nil!, review.label, review.number, repository.full_name, review.source_ref, latest.try(&.head_sha),
          batch.author_name, batch.summary, tasks.map(&.id.not_nil!), listed, general)
      end

      def progress(task_id : Int64, message : String, failed : Bool = false) : Views::Done
        task = AgentTask.find?(task_id)
        raise Missing.new("There is no task #{task_id} for you") unless task && task.agent_id == agent.id
        text = message.strip
        raise Refused.new("Say what you are doing, in a sentence") if text.empty?
        raise Refused.new("Task #{task_id} is #{task.state}; it takes no more updates") unless task.state == AgentTask::CLAIMED
        if failed
          Tasks.fail(task, text)
          Views::Done.new(true, "Recorded: you could not do task #{task_id}. A person takes it from here.")
        else
          Tasks.progress(task, text)
          Views::Done.new(true, "Shown to the reviewers.")
        end
      end

      def reply(thread_id : Int64, body : String, finish_task : Bool = false) : Views::Done
        thread = ReviewThread.find?(thread_id)
        review = thread.try { |found| Review.find?(found.review_id) }
        raise Missing.new("There is no thread #{thread_id} for you") unless thread && review && review.organization_id == agent.organization_id
        unless review.agent_id == agent.id || thread.agent_id == agent.id
          raise Refused.new("You can reply only in threads of reviews you opened, or in threads you opened; #{review.label} is #{review.author_name}'s")
        end
        Threads::Open.new.reply(review, thread, author, body)
        if finish_task
          AgentTask.where(thread_id: thread_id, agent_id: agent.id.not_nil!, state: AgentTask::CLAIMED).all.each { |task| Tasks.finish(task) }
        end
        Views::Done.new(true, finish_task ? "Replied, and the instruction is marked as answered." : "Replied.")
      rescue ex : Threads::Refused
        raise Refused.new(ex.message)
      end

      # Asks for the review to be landed. Vintage lands only what its policy lets through.
      def land(number : Int32) : Views::Done
        review, repository = own_review!(number)
        if blocker = Landing::Queue.blocker(review, repository)
          raise Refused.new(blocker)
        end
        if refusal = Landing::Queue.refusal(organization, review, repository)
          raise Refused.new(refusal)
        end
        Views::Done.new(true, Landing::Queue.request(organization, review, repository, agent.name))
      end

      # What this agent sees: what the person who answers for it sees.
      private def visibility : Repositories::Visibility
        @visibility ||= Repositories::Visibility.for(agent, organization)
      end

      private def author : Reviews::Author
        Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id)
      end

      private def organization : Organization
        @organization ||= Organization.find!(agent.organization_id)
      end

      private def repository!(name : String) : Repository
        name = name.strip
        raise Refused.new("Name the repository, as `owner/name`. `vintage_list_repositories` lists yours.") if name.empty?
        found = Registry.repositories(agent).find { |repository| repository.full_name.compare(name, case_insensitive: true) == 0 || repository.name == name }
        found || raise Missing.new("#{name} is not a repository you were given")
      end

      # A review the agent may read: one in a repository it was given.
      private def review!(number : Int32) : {Review, Repository}
        review = Review.find_by(organization_id: agent.organization_id, number: number)
        repository = review.try { |found| Repository.find?(found.repository_id) }
        raise Missing.new("There is no review V-#{number} for you") unless review && repository && Registry.may_use?(agent, repository)
        {review, repository}
      end

      private def own_review!(number : Int32) : {Review, Repository}
        review, repository = review!(number)
        raise Refused.new("#{review.label} was opened by #{review.author_name}. You can change only the reviews you opened.") unless review.agent_id == agent.id
        {review, repository}
      end

      private def own_task!(id : Int64, review : Review) : AgentTask
        task = AgentTask.find?(id)
        raise Missing.new("There is no task #{id} for you") unless task && task.agent_id == agent.id
        raise Refused.new("Task #{id} asks you to review a change; answer it with vintage_give_verdict") if task.review?
        raise Refused.new("Task #{id} belongs to another review, not #{review.label}") unless task.review_id == review.id
        raise Refused.new("Task #{id} is already #{task.state}") unless task.live?
        task
      end

      private def url(review : Review) : String
        "#{Address.base}/#{organization.slug}/reviews/#{review.number}"
      end

      # Stores what the call said about the proof and, when the revision has been read already, starts proving it
      # (otherwise reading it starts the proof). Part of the sentence the agent is told.
      private def prove(result : Reviews::Submit::Result, proof : Proofs::Change) : String
        Proofs.declare(result.review, proof.declaration) if proof.given
        declaration = Proofs.declared(result.review) || return ""
        revision = Revision.find?(result.revision.id.not_nil!)
        Proofs.start(result.review, revision) if revision && revision.ready?
        declaration.kind == Proof::FIX ? " and will prove the fix with #{declaration.tests.join(", ")}" : " and will prove the refactor"
      end

      # Vintage may have made a revision from the push already. Until the branch is read again it is not known
      # whether this is that commit or a newer one, so the reply does not promise a number that may not last.
      private def added(result : Reviews::Submit::Result, target : Review, described : Bool) : String
        said = described ? ", with what you now say about it" : ""
        known = result.may_be || return "Added #{result.revision.label} to #{target.label}#{said}"
        "Submitted #{target.source_ref} for #{target.label}#{said}: it stays #{known.label} if the branch has not " \
        "moved since, and becomes #{result.revision.label} if it has"
      end

      private def submitted(result : Reviews::Submit::Result, message : String, tasks : Array(AgentTask)) : Views::Submitted
        Views::Submitted.new(result.review.label, result.review.number, (result.may_be || result.revision).number, url(result.review),
          message, tasks.map(&.id.not_nil!))
      end

      private def revision_info(revision : Revision) : Views::RevisionInfo
        Views::RevisionInfo.new(revision.number, revision.state, revision.head_sha, revision.error, revision.risk,
          revision.files_count, revision.additions, revision.deletions)
      end

      private def policy(review : Review, repository : Repository, revisions : Array(Revision)) : Views::PolicyInfo
        target = Reviews::Standing.target(revisions)
        status = target.try { |revision| Reviews::Standing.of(organization, revision) }
        return Views::PolicyInfo.new("unknown", false, ["The latest revision has not been read yet."]) unless status
        return Views::PolicyInfo.new("waived", true, [] of String) if status.waived?
        Views::PolicyInfo.new(status.satisfied? ? "satisfied" : "waiting", status.satisfied?,
          status.sentences.map { |sentence| visibility.on(review).scrub(repository, sentence) })
      end

      private def landing(review : Review, repository : Repository) : Views::LandingInfo
        standing = Landing::Standing.of(review, repository)
        state = standing.state.in?("none", "off") ? "not_requested" : standing.state
        checks = standing.checks.map { |check| Views::CheckInfo.new(check.name, check.state, check.summary) }
        Views::LandingInfo.new(state, standing.sentence.presence.try { |said| visibility.on(review).scrub(repository, said) }, review.land_requested_by, review.land_requested_at, checks)
      end

      private def threads(review : Review, repository : Repository) : Array(Views::ThreadInfo)
        id = review.id.not_nil!
        sight = visibility.on(review)
        found = ReviewThread.where(review_id: id).order(id: :asc).all
          .select { |thread| sight.visible?(repository, thread.path, thread.origin_path) }
        return [] of Views::ThreadInfo if found.empty?
        comments = Comment.where(review_id: id).order(id: :asc).all.group_by(&.thread_id)
        tasks = AgentTask.where(review_id: id).order(id: :asc).all.group_by(&.thread_id)
        found.map do |thread|
          own = tasks[thread.id]? || [] of AgentTask
          said = (comments[thread.id.not_nil!]? || [] of Comment).map do |comment|
            Views::CommentInfo.new(comment.author_name, comment.author_kind, comment.body, comment.instruction, comment.created_at, comment.id, comment.erased?)
          end
          Views::ThreadInfo.new(thread.id.not_nil!, thread.state, thread.outdated, thread.path, thread.line, thread.side,
            thread.snippet, said, own.last?.try(&.id), own.last?.try(&.state), own.size)
        end
      end

      private def task_info(task : AgentTask, resumed : Bool) : Views::TaskInfo
        review = Review.find!(task.review_id)
        repository = Repository.find!(review.repository_id)
        thread = task.thread_id.try { |id| ReviewThread.find?(id) }
        comment = task.comment_id.try { |id| Comment.find?(id) }
        latest = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first
        Views::TaskInfo.new(task.id.not_nil!, task.kind, review.label, review.number, review.title, repository.full_name,
          review.base_ref, review.source_ref, latest.try(&.head_sha), task.thread_id, thread.try(&.path), thread.try(&.line),
          thread.try(&.snippet), task.instruction, comment.try(&.author_name), task.round, Tasks::MAX_ROUNDS, resumed)
      end
    end
  end
end
