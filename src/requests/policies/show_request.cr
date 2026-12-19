module Vintage
  struct Policies::ShowRequest
    include Azu::Request

    # "Try it on a review": the number of an open review.
    getter review : String = ""

    validate review, size: 0..9
  end
end
