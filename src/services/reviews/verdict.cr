module Vintage
  module Reviews
    # The approval side of one review for one viewer: what the latest revision still needs, whether the viewer
    # has approved it, and whether they may.
    class Verdict
      # The revision approvals are given to; nil while the latest one is being read.
      getter target : Revision?
      getter status : Policy::Status?
      # The conflict the target has with the branch it is for, when there is one.
      getter conflict : ReviewConflict?
      getter? mine : Bool = false
      # Why the viewer cannot approve, when they cannot.
      getter refusal : String?
      # What an approval by the viewer would leave open: "" when it would complete the review.
      getter remaining : String = ""
      # Whether the viewer may close the review, or reopen a closed one.
      getter? can_close : Bool = false
      getter? can_reopen : Bool = false

      def initialize(organization : Organization, review : Review, repository : Repository, revisions : Array(Revision),
                     user : User, can_write : Bool,
                     visibility : Repositories::Visibility = Repositories::Visibility.everything)
        @target = target = Standing.target(revisions)
        @conflict = Conflicts.of(review, target)
        @refusal = Approve.refusal(review, repository, target, user, can_write, visibility)
        @can_close = Close.refusal(review, user, can_write).nil?
        @can_reopen = Close.reopen_refusal(review, user, can_write).nil?
        return unless target
        @status = status = Standing.of(organization, target)
        return unless status
        @mine = status.approved_by?(user.github_id)
        @remaining = remaining(organization, review, target, status, user) if @refusal.nil? && !@mine
      end

      def can_approve? : Bool
        refusal.nil? && !mine? && !target.nil?
      end

      private def remaining(organization : Organization, review : Review, target : Revision, status : Policy::Status, user : User) : String
        return "" unless github_id = user.github_id
        mine = Approval.new(review.id.not_nil!, target.id.not_nil!, github_id, user.login || "you")
        after = Policy::Status.for(status.requirements, status.approvals + [mine], Policy::Teams.for(organization),
          Standing.excluded(review), status.proven, status.trusted?, status.agent_votes, status.agents_count?)
        after.open.map { |line| line.ask(line.missing) }.join(" and ")
      end
    end
  end
end
