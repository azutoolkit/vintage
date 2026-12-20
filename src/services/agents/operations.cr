module Vintage
  module Agents
    # Everything a connected agent can do, for one agent. The MCP tools and the REST API both end here, so
    # they cannot drift apart. An agent reads the reviews of the repositories it was given and changes only
    # the reviews it opened. It cannot approve.
    class Operations
      getter agent : Agent
      @organization : Organization?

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
                 proof : Proofs::Change = Proofs::Change.keep) : Views::Submitted
        if number = review
          target, _ = own_review!(number)
          tasks = answers.uniq.map { |id| own_task!(id, target).as(AgentTask) }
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
          added = "Added #{result.revision.label} to #{target.label}"
          added += ", with what you now say about it" if described
          submitted(result, "#{added}. Vintage is reading the diff#{proved}.", tasks)
        else
          raise Refused.new("`answers` needs `review`: a task is answered with a new revision of its review") unless answers.empty?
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
          latest.try { |revision| revision_info(revision) }, policy(review, revisions), landing(review, repository), threads(review),
          review.pull_number.try { |pull| PullRequests.url(repository, pull) }, proof_info(review, latest), trust_info(review, latest))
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
        ways = task.thread_id ? "Answer with a new revision (`answers`), or reply in the thread with `finish_task`, or report that you cannot." : "Answer with a new revision (`answers`), or report that you cannot."
        Views::Work.new(info, "#{note} #{ways}")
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
        raise Refused.new("You can reply only in threads of reviews you opened; #{review.label} is #{review.author_name}'s") unless review.agent_id == agent.id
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

      private def submitted(result : Reviews::Submit::Result, message : String, tasks : Array(AgentTask)) : Views::Submitted
        Views::Submitted.new(result.review.label, result.review.number, result.revision.number, url(result.review),
          message, tasks.map(&.id.not_nil!))
      end

      private def revision_info(revision : Revision) : Views::RevisionInfo
        Views::RevisionInfo.new(revision.number, revision.state, revision.head_sha, revision.error, revision.risk,
          revision.files_count, revision.additions, revision.deletions)
      end

      private def policy(review : Review, revisions : Array(Revision)) : Views::PolicyInfo
        target = Reviews::Standing.target(revisions)
        status = target.try { |revision| Reviews::Standing.of(organization, revision) }
        return Views::PolicyInfo.new("unknown", false, ["The latest revision has not been read yet."]) unless status
        return Views::PolicyInfo.new("waived", true, [] of String) if status.waived?
        Views::PolicyInfo.new(status.satisfied? ? "satisfied" : "waiting", status.satisfied?, status.sentences)
      end

      private def landing(review : Review, repository : Repository) : Views::LandingInfo
        standing = Landing::Standing.of(review, repository)
        state = standing.state.in?("none", "off") ? "not_requested" : standing.state
        checks = standing.checks.map { |check| Views::CheckInfo.new(check.name, check.state, check.summary) }
        Views::LandingInfo.new(state, standing.sentence.presence, review.land_requested_by, review.land_requested_at, checks)
      end

      private def threads(review : Review) : Array(Views::ThreadInfo)
        id = review.id.not_nil!
        found = ReviewThread.where(review_id: id).order(id: :asc).all
        return [] of Views::ThreadInfo if found.empty?
        comments = Comment.where(review_id: id).order(id: :asc).all.group_by(&.thread_id)
        tasks = AgentTask.where(review_id: id).order(id: :asc).all.group_by(&.thread_id)
        found.map do |thread|
          own = tasks[thread.id]? || [] of AgentTask
          said = (comments[thread.id.not_nil!]? || [] of Comment).map do |comment|
            Views::CommentInfo.new(comment.author_name, comment.author_kind, comment.body, comment.instruction, comment.created_at)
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
