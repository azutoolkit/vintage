module Vintage
  module Notify
    # The sentence each event is told in. Plain text: the page escapes it, and a channel gets it as is.
    module Lines
      TITLE_MAX = 80

      def self.approval_needed(review : Review, status : Policy::Status) : String
        "#{review.label} is waiting for approval: #{title(review)}. #{status.open.map(&.sentence).join(" ")}"
      end

      def self.comment(review : Review, comment : Comment) : String
        verb = comment.instruction ? "left an instruction" : "commented"
        "#{comment.author_name} #{verb} on #{review.label}: #{title(review)}."
      end

      def self.batch(review : Review, batch : ReviewBatch) : String
        count = batch.comments_count == 1 ? "1 comment" : "#{batch.comments_count} comments"
        sent = batch.to_agent ? " and sent them to #{review.author_name}" : ""
        "#{batch.author_name} left #{count} on #{review.label}#{sent}: #{title(review)}."
      end

      def self.did_not_land(review : Review, reason : String) : String
        "#{review.label} did not land. #{reason}"
      end

      def self.conflicts(review : Review, paths : Array(String)) : String
        "#{review.label} cannot land as it is: #{title(review)}. #{Landing::Failure.conflict(review.base_ref, paths)}"
      end

      def self.unproved(review : Review, revision : Revision, reason : String) : String
        "#{revision.label} of #{review.label} was not proved: #{title(review)}. #{reason}".strip
      end

      def self.agent_stuck(review : Review, task : AgentTask) : String
        if task.failure == Agents::Quiet::REASON
          return "#{review.author_name} went quiet on a task for #{review.label} twice: it was handed back once, and it has failed now."
        end
        why = task.failure.try(&.presence)
        "#{review.author_name} gave up on a task for #{review.label}#{why ? ": #{why}" : "."}"
      end

      def self.trust_lost(agent : Agent, strike : AgentStrike, review : Review) : String
        sha = strike.sha.try { |full| " (#{full[0, 7]})" } || ""
        why = case strike.kind
              when AgentStrike::REVERT then "#{review.label}#{sha} was reverted"
              when AgentStrike::RED    then "the default branch went red on #{review.label}#{sha}"
              else                          "@#{strike.by_login} withdrew it"
              end
        "#{agent.name} lost the trust it had earned: #{why}. Its changes need their usual approvals again."
      end

      def self.agent_reviewed(review : Review, verdict : AgentVerdict, reviewer : Agent) : String
        said = case verdict.verdict
               when AgentVerdict::APPROVE then "approved"
               when AgentVerdict::CHANGES then "asked for changes on"
               else                            "commented on"
               end
        "#{reviewer.name} #{said} #{review.label}: #{title(review)}."
      end

      def self.approved(review : Review, proved : Bool = false) : String
        "#{review.label} has its approvals#{proved ? " and its proof" : ""}: #{title(review)}."
      end

      def self.landed(review : Review, repository : Repository, sha : String) : String
        "#{review.label} landed on #{repository.default_branch} as #{sha[0, 7]}: #{title(review)}."
      end

      private def self.title(review : Review) : String
        text = review.title.strip.rchop('.')
        text.size > TITLE_MAX ? "#{text[0, TITLE_MAX - 1]}…" : text
      end
    end
  end
end
