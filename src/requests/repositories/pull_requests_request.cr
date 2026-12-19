module Vintage
  struct Repositories::PullRequestsRequest
    include Azu::Request

    # "on" when the box is ticked; a browser sends nothing for an empty one.
    getter mirror : String = ""

    validate mirror, in: ["", "on"]
  end
end
