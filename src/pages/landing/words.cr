module Vintage
  # Wording the landing pages share.
  module Landing::Words
    # What a search for the failing commit is doing, or how it ended, in one sentence.
    def self.bisect(bisection : Bisection, branch : String) : String
      left = bisection.range.size
      case bisection.state
      when Bisection::RUNNING
        if sha = bisection.testing_sha
          "Bisect is asking CI about #{sha[0, 7]}, commit #{bisection.steps} of this search. #{left} of #{bisection.candidates} commits can still be the one."
        else
          "Bisect is looking for the commit among #{left} of #{bisection.candidates}."
        end
      when Bisection::FOUND
        culprit = bisection.culprit_sha.try(&.[0, 7]) || "a commit"
        found = "Bisect found it: #{branch} started failing with #{culprit}."
        bisection.reason.try { |reason| "#{found} #{reason}" } || found
      when Bisection::CANCELLED
        "Bisect stopped: #{bisection.reason}"
      else
        "Bisect could not tell which commit it was. #{bisection.reason} Pick the commit to revert below."
      end
    end

    def self.health(verdict : Landing::Checks::Verdict, branch : String) : {String, String}
      case verdict
      when .passed?  then {"ok", "#{branch} is passing"}
      when .failed?  then {"bad", "#{branch} is failing"}
      when .pending? then {"med", "Checks are running on #{branch}"}
      else                {"hollow", "No checks reported on #{branch}"}
      end
    end

    def self.verdict(verdict : Landing::Checks::Verdict) : {String, String}
      case verdict
      when .passed?  then {"ok", "Passed"}
      when .failed?  then {"bad", "Failed"}
      when .pending? then {"med", "Running"}
      else                {"hollow", "No checks"}
      end
    end

    def self.line(queued : Int32, testing : Int32) : String
      parts = [] of String
      parts << "#{testing} under test" if testing > 0
      parts << "#{queued} in line" if queued > 0
      parts.empty? ? "Nothing in line" : parts.join(", ")
    end

    # Where an agent's repair of a stopped change stands; "" when nobody was asked.
    def self.repair(task : AgentTask?, agent : String) : String
      return "" unless task
      case task.state
      when AgentTask::QUEUED  then "#{agent} was asked to repair it."
      when AgentTask::CLAIMED then task.progress.presence || "#{agent} is repairing it."
      when AgentTask::DONE    then "#{agent} answered with a new revision."
      else                         "#{agent} could not repair it. A person takes it from here."
      end
    end

    def self.stopped(organization : Organization, items : Array(Landing::Board::Stopped), names : Hash(Int64, String),
                     visibility : Repositories::Visibility = Repositories::Visibility.everything)
      items.map do |item|
        {
          "label"      => item.review.label,
          "title"      => item.review.title,
          "href"       => "/#{organization.slug}/reviews/#{item.review.number}",
          "repository" => names[item.review.repository_id]? || "",
          "author"     => item.review.author_name,
          "agent"      => item.review.by_agent?,
          "retry"      => "/#{organization.slug}/reviews/#{item.review.number}#landing",
          "why"        => visibility.on(item.review).scrub(nil, item.entry.failure || "It did not land."),
          "repair"     => repair(item.repair, item.review.author_name),
          "at"         => item.entry.finished_at,
        }
      end
    end
  end
end
