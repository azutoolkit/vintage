module Vintage
  struct AgentReviews::CreateRequest
    include Azu::Request

    # The name of the agent asked to review.
    getter agent : String = ""

    validate agent, size: 1..40
  end
end
