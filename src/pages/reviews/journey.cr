module Vintage
  # The line under a review's title: how far the change is on its way to the default branch, in at most four words
  # or so per step, and the one thing the viewer can do next. It points at the parts of the page where things are
  # done and never does them itself.
  struct Reviews::Journey
    DONE = "done"
    NOW  = "now"
    TODO = "todo"
    BAD  = "bad"

    # `state` is one of the four above; the words say the same thing without it.
    record Step, words : String, state : String, href : String

    # `label` and `href` are empty when there is nothing for the viewer to do.
    record Next, label : String, href : String

    # What the reader still has to look at on the page: the hunks it steps through and what they are called, and
    # the comments the viewer has not sent.
    record Reading, hunks : Int32, word : String, drafts : Int32, on_target : Bool

    getter steps : Array(Step)
    getter next : Next

    # `there` gives the address of a part of the page: the part and an anchor in it.
    def initialize(@review : Review, @verdict : Reviews::Verdict, @landing : Landing::Panel, @reading : Reading,
                   @base : String, @there : Proc(String, String, String))
      @steps = [described, proved, approved, landed].compact
      @next = following
    end

    private def described : Step
      return Step.new("Not described", TODO, "#intent") if @review.intent.blank? && @review.why.blank?
      beyond = @verdict.target.try { |target| Reviews::Approve.flagged?(@review, target) }
      beyond ? Step.new("Does more than described", BAD, "#mismatch") : Step.new("Described", DONE, "#intent")
    end

    # Only for a change that declares a proof, has one, or needs one.
    private def proved : Step?
      proof = @verdict.target.try { |target| Proofs.of(target) }
      needed = @verdict.status.try(&.proof_line)
      return unless proof || needed || Proofs.declared(@review)
      case proof.try(&.state)
      when Proof::PROVED                   then Step.new("Proved", DONE, "#proof")
      when Proof::BUILDING, Proof::TESTING then Step.new("Being proved", NOW, "#proof")
      when Proof::UNPROVED                 then Step.new("Not proved", BAD, "#proof")
      else                                      Step.new("No proof yet", TODO, needed ? "#approval" : "#proof")
      end
    end

    private def approved : Step?
      status = @verdict.status
      return (@review.open? ? Step.new("Not read yet", TODO, "#revisions") : nil) unless status
      open = status.open
      if open.empty?
        nobody = status.lines.all? { |line| line.need.approvals == 0 } && status.approvals.empty?
        return Step.new(nobody ? "No approval needed" : "Approved", DONE, "#approval")
      end
      return unless @review.open?
      missing = open.sum(&.missing)
      teams = open.compact_map(&.need.team).uniq!.map { |team| "@#{team}" }
      Step.new("Needs #{missing} approval#{missing == 1 ? "" : "s"}#{teams.empty? ? "" : " (#{teams.join(", ")})"}", NOW, "#approval")
    end

    private def landed : Step?
      return Step.new("Closed", TODO, "#details") if @review.closed?
      return Step.new("Already on #{@review.base_ref}", DONE, "#landing") if @landing.standing.already_there?
      case @landing.standing.state
      when "landed"    then Step.new("Landed", DONE, "#landing")
      when "testing"   then Step.new("Testing", NOW, "#landing")
      when "queued"    then Step.new("In line to land", NOW, "#landing")
      when "failed"    then Step.new("Did not land", BAD, "#landing")
      when "conflict"  then Step.new("Did not land: conflict", BAD, "#landing")
      when "requested" then Step.new("Lands when ready", TODO, "#landing")
      when "off"       then @verdict.conflict ? Step.new("Conflicts", BAD, "#conflicts") : nil
      else
        return Step.new("Conflicts", BAD, "#conflicts") if @verdict.conflict
        @landing.ready? ? Step.new("Ready to land", NOW, "#landing") : Step.new("Not landed", TODO, "#landing")
      end
    end

    private def following : Next
      return Next.new("", "") unless @review.open?
      if @reading.drafts > 0
        return Next.new("Send #{@reading.drafts} comment#{@reading.drafts == 1 ? "" : "s"}", @there.call("activity", "pending"))
      end
      return Next.new("Resolve conflicts", "#{@base}/conflicts") if @verdict.conflict
      return Next.new("See why it stopped", @there.call("overview", "landing")) if @landing.standing.stopped? && !@landing.standing.already_there?
      return reading_next if @verdict.can_approve? && @verdict.status.try(&.satisfied?) == false
      if @landing.can_request? && @landing.ready?
        return Next.new(@landing.action(@review.label), @there.call("overview", "landing"))
      end
      Next.new("", "")
    end

    private def reading_next : Next
      target = @verdict.target
      return Next.new("Read #{target.label}", "#{@base}?rev=#{target.number}&tab=diff") if target && !@reading.on_target
      return Next.new("Read the diff", @there.call("diff", "files")) if @reading.hunks.zero?
      Next.new("Review #{@reading.hunks} #{@reading.word}#{@reading.hunks == 1 ? "" : "s"}", @there.call("diff", "risk-1"))
    end
  end
end
