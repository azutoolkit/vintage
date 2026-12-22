module Vintage
  # Tells people that something needs them, or that something of theirs happened. Whoever needs a person
  # calls one method here; who is told, in which words and through which channel is decided here and
  # nowhere else.
  #
  # An event is stored once per person (`Notification`), so calling twice tells once. Nobody is told about
  # what they did themselves, and nobody about a repository they cannot read.
  module Notify
    APPROVAL_NEEDED = "approval_needed"
    COMMENT         = "comment"
    DID_NOT_LAND    = "did_not_land"
    AGENT_STUCK     = "agent_stuck"
    APPROVED        = "approved"
    LANDED          = "landed"
    RED             = "red"
    UNPROVED        = "unproved"
    TRUST_LOST      = "trust_lost"
    AGENT_REVIEWED  = "agent_reviewed"
    CONFLICTS       = "conflicts"

    # Shown on the "For you" page.
    SHOWN = 100
    # Older rows are removed.
    KEPT = 90.days

    # A revision has been read and still needs approvals: the members of the teams it waits for.
    def self.approval_needed(review : Review, revision : Revision, organization : Organization) : Nil
      quietly(APPROVAL_NEEDED) do
        status = Reviews::Standing.of(organization, revision)
        next if status.nil? || status.satisfied?
        event = Event.new(review.organization_id, APPROVAL_NEEDED, "#{APPROVAL_NEEDED}:#{revision.id}", Lines.approval_needed(review, status))
        tell(event, Recipients.approvers(organization, status), review: review, actor: Recipients.owner(review))
      end
    end

    # Someone wrote in a thread: whoever the review belongs to, and whoever started the thread. What an
    # agent writes on its own review goes only to the person it answers.
    def self.comment(review : Review, thread : ReviewThread, comment : Comment) : Nil
      quietly(COMMENT) do
        event = Event.new(review.organization_id, COMMENT, "#{COMMENT}:#{comment.id}", Lines.comment(review, comment))
        people = [Recipients.person(thread.author_user_id)]
        people << Recipients.owner(review) if comment.author_kind == Review::USER
        tell(event, people.compact, review: review, actor: Recipients.person(comment.author_user_id))
      end
    end

    # Someone sent their comments together: told once, not once per comment.
    def self.batch(review : Review, batch : ReviewBatch) : Nil
      quietly(COMMENT) do
        event = Event.new(review.organization_id, COMMENT, "batch:#{batch.id}", Lines.batch(review, batch))
        tell(event, [Recipients.owner(review)].compact, review: review, actor: Recipients.person(batch.author_user_id))
      end
    end

    def self.did_not_land(review : Review, entry : LandingEntry, reason : String) : Nil
      quietly(DID_NOT_LAND) do
        event = Event.new(review.organization_id, DID_NOT_LAND, "#{DID_NOT_LAND}:#{entry.id}", Lines.did_not_land(review, reason))
        tell(event, Recipients.landing(review, entry), review: review)
      end
    end

    # A revision under review does not merge into its target branch: the person the review belongs to, once per
    # revision however often the branch moves.
    def self.conflicts(review : Review, revision : Revision, paths : Array(String)) : Nil
      quietly(CONFLICTS) do
        event = Event.new(review.organization_id, CONFLICTS, "#{CONFLICTS}:#{revision.id}", Lines.conflicts(review, paths))
        tell(event, [Recipients.owner(review)].compact, review: review)
      end
    end

    # A revision's proof failed: the person the review belongs to.
    def self.unproved(review : Review, proof : Proof) : Nil
      quietly(UNPROVED) do
        revision = Revision.find?(proof.revision_id) || next
        event = Event.new(review.organization_id, UNPROVED, "#{UNPROVED}:#{proof.id}", Lines.unproved(review, revision, proof.reason || ""))
        tell(event, [Recipients.owner(review)].compact, review: review)
      end
    end

    # An agent gave up on a task: the person who answers for it.
    def self.agent_stuck(review : Review, task : AgentTask) : Nil
      quietly(AGENT_STUCK) do
        event = Event.new(review.organization_id, AGENT_STUCK, "#{AGENT_STUCK}:#{task.id}", Lines.agent_stuck(review, task))
        tell(event, [Recipients.supervisor(task.agent_id)].compact, review: review)
      end
    end

    # An agent lost the trust it had earned: its supervisor.
    def self.trust_lost(agent : Agent, strike : AgentStrike, review : Review) : Nil
      quietly(TRUST_LOST) do
        event = Event.new(agent.organization_id, TRUST_LOST, "#{TRUST_LOST}:#{strike.id}", Lines.trust_lost(agent, strike, review))
        tell(event, [agent.supervisor_github_id], review: review, actor: strike.by_login.try { |login| Recipients.member(agent.organization_id, login) })
      end
    end

    # A reviewer agent gave its verdict: the person the review belongs to, and the person who asked for the review.
    def self.agent_reviewed(review : Review, verdict : AgentVerdict, reviewer : Agent, task : AgentTask) : Nil
      quietly(AGENT_REVIEWED) do
        event = Event.new(review.organization_id, AGENT_REVIEWED, "#{AGENT_REVIEWED}:#{verdict.id}:#{task.id}",
          Lines.agent_reviewed(review, verdict, reviewer))
        asker = task.requested_by.try { |by| by.starts_with?(Agents::Reviewers::POLICY) ? nil : Recipients.member(review.organization_id, by) }
        tell(event, [Recipients.owner(review), asker].compact, review: review)
      end
    end

    # An approval was given. Tells the review's owner when it was the last one the policy asked for.
    # `by` is whoever gave what was still missing: an approval, or nobody when it was the proof.
    def self.approved(review : Review, revision : Revision, by : User? = nil) : Nil
      quietly(APPROVED) do
        organization = Organization.find?(review.organization_id) || next
        status = Reviews::Standing.of(organization, revision)
        next unless status && status.satisfied?
        event = Event.new(review.organization_id, APPROVED, "#{APPROVED}:#{revision.id}", Lines.approved(review, status.proof_line.try(&.met?) || false))
        tell(event, [Recipients.owner(review)].compact, review: review, actor: by.try(&.github_id))
      end
    end

    def self.landed(review : Review, entry : LandingEntry, repository : Repository, sha : String) : Nil
      quietly(LANDED) do
        event = Event.new(review.organization_id, LANDED, "#{LANDED}:#{entry.id}", Lines.landed(review, repository, sha))
        tell(event, Recipients.landing(review, entry), review: review)
      end
    end

    # A check failed on the default branch: whoever asked for the landing that put the commit there.
    def self.red(repository : Repository, sha : String, line : String) : Nil
      quietly(RED) do
        event = Event.new(repository.organization_id, RED, "#{RED}:#{repository.id}:#{sha}", line)
        tell(event, Recipients.landed(repository, sha), repository: repository)
      end
    end

    # The commit a default branch started failing with is known: whoever asked for the landing that put it there,
    # and the person who answers for the agent whose change it was.
    def self.culprit(repository : Repository, sha : String, line : String, revert : Review?) : Nil
      quietly(RED) do
        event = Event.new(repository.organization_id, RED, "#{RED}:culprit:#{repository.id}:#{sha}", line)
        tell(event, Recipients.culprit(repository, sha), review: revert, repository: repository)
      end
    end

    def self.unread(organization : Organization, github_user_id : Int64?) : Int32
      return 0 unless github_user_id
      Notification.where(organization_id: organization.id.not_nil!, github_user_id: github_user_id, read_at: nil).count.to_i
    end

    # The newest notifications of one person in one organization.
    def self.for(organization : Organization, github_user_id : Int64) : Array(Notification)
      Notification.where(organization_id: organization.id.not_nil!, github_user_id: github_user_id)
        .order(id: :desc).limit(SHOWN).all
    end

    # `review` nil marks everything of this person in the organization as read.
    def self.read(organization : Organization, github_user_id : Int64?, review : Review? = nil) : Nil
      return unless github_user_id
      scope = Notification.where(organization_id: organization.id.not_nil!, github_user_id: github_user_id, read_at: nil)
      scope = scope.where(review_id: review.id.not_nil!) if review
      return unless scope.exists?
      scope.update_all(read_at: Time.utc, updated_at: Time.utc)
      Live.person(organization.id.not_nil!, github_user_id)
    end

    def self.prune(now : Time = Time.utc) : Nil
      Notification.where { created_at < now - KEPT }.delete_all
    end

    private record Event, organization_id : Int64, kind : String, key : String, line : String

    # A notification that cannot be worked out, stored or sent never fails what caused it.
    private def self.quietly(kind : String, &) : Nil
      yield
    rescue ex
      Log.warn { "A notification (#{kind}) was not delivered: #{ex.message}" }
    end

    private def self.tell(event : Event, people : Array(Int64), review : Review? = nil, repository : Repository? = nil,
                          actor : Int64? = nil) : Nil
      repository ||= review.try { |about| Repository.find?(about.repository_id) }
      return unless repository
      Recipients.readers(repository, people.uniq.reject { |id| id == actor }).each do |github_user_id|
        Live.person(event.organization_id, github_user_id) if store(event, github_user_id, repository, review)
      end
      # The channel's row is what makes an event reach the channel once.
      posted = store(event, Notification::CHANNEL, repository, review)
      Background.notify_slack(posted) if posted && Slack.set?(event.organization_id)
    end

    # The new row's id, or nil when this person had been told already.
    private def self.store(event : Event, github_user_id : Int64, repository : Repository, review : Review?) : Int64?
      now = Time.utc
      VintageDB.insert.into(:notifications)
        .values(organization_id: event.organization_id, github_user_id: github_user_id, kind: event.kind, key: event.key,
          line: event.line, repository_id: repository.id.not_nil!, review_id: review.try(&.id), created_at: now, updated_at: now)
        .on_conflict(:github_user_id, :key).do_nothing
        .back(:id).get(Int64)
    end
  end
end
