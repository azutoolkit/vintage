module Vintage
  # Wording the landing pages share.
  module Landing::Words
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

    def self.stopped(organization : Organization, items : Array(Landing::Board::Stopped), names : Hash(Int64, String))
      items.map do |item|
        {
          "label"      => item.review.label,
          "title"      => item.review.title,
          "href"       => "/#{organization.slug}/reviews/#{item.review.number}",
          "repository" => names[item.review.repository_id]? || "",
          "author"     => item.review.author_name,
          "agent"      => item.review.by_agent?,
          "why"        => item.entry.failure || "It did not land.",
          "repair"     => repair(item.repair, item.review.author_name),
          "at"         => item.entry.finished_at,
        }
      end
    end
  end
end
