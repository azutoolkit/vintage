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
      # the new revision is the answer to.
      def submit(repository : String = "", head : String = "", title : String = "", intent : String = "",
                 why : String = "", claims : Array(Reviews::Claims::Input) = [] of Reviews::Claims::Input,
                 base : String = "", review : Int32? = nil, answers : Array(Int64) = [] of Int64) : Views::Submitted
        if number = review
          target, _ = own_review!(number)
          tasks = answers.uniq.map { |id| own_task!(id, target).as(AgentTask) }
          result = Reviews::Submit.new.revise(target, author, head)
          tasks.each { |task| Tasks.finish(task, result.revision) }
          submitted(result, "Added #{result.revision.label} to #{target.label}. Vintage is reading the diff.", tasks)
        else
          raise Refused.new("`answers` needs `review`: a task is answered with a new revision of its review") unless answers.empty?
          chosen = repository!(repository)
          result = Reviews::Submit.new.open(chosen, author, title, head, base, intent, why, claims)
          submitted(result, "Opened #{result.review.label}. Vintage is reading the diff.", [] of AgentTask)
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
          latest.try { |revision| revision_info(revision) }, policy(review, revisions), landing(review), threads(review))
      end

      # The next instruction for the agent, waiting up to `wait` for one.
      def work(wait : Time::Span = Time::Span.zero) : Views::Work
        found = Waiting.next(agent, wait)
        return Views::Work.new(nil, "Nothing to do right now. Call again to keep waiting.") unless found
        task, resumed = found
        info = task_info(task, resumed)
        note = resumed ? "You already hold this task. Finish it before asking for more." : "Claimed for you."
        Views::Work.new(info, "#{note} Answer with a new revision (`answers`), or reply in the thread with `finish_task`, or report that you cannot.")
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
        raise Refused.new("#{review.label} is #{review.status}") unless review.open?
        raise Refused.new("Landing through Vintage is off for #{repository.full_name}. An owner turns it on under Settings, Repositories.") unless repository.landing_enabled
        return Views::Done.new(true, "#{review.label} is already waiting to land.") if review.land_requested_at

        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        target = Reviews::Standing.target(revisions) || raise Refused.new("The latest revision of #{review.label} has not been read yet. Try again in a moment.")
        status = Reviews::Standing.of(organization, target) || raise Refused.new("#{review.label} cannot be judged yet")
        unless status.satisfied?
          raise Refused.new("#{review.label} cannot land yet. #{status.open.map(&.sentence).join(" ")}")
        end
        Review.where(id: review.id.not_nil!).update_all(land_requested_at: Time.utc, land_requested_by: agent.name, updated_at: Time.utc)
        Live.review(review, "landing")
        Views::Done.new(true, "#{review.label} is waiting to land.")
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
        Views::PolicyInfo.new(status.satisfied? ? "satisfied" : "waiting", status.satisfied?, status.lines.map(&.sentence))
      end

      private def landing(review : Review) : Views::LandingInfo
        state = if review.status == Review::LANDED
                  "landed"
                elsif review.land_requested_at
                  "requested"
                else
                  "not_requested"
                end
        Views::LandingInfo.new(state, review.land_requested_by, review.land_requested_at)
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
