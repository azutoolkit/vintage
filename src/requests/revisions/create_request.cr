module Vintage
  struct Revisions::CreateRequest
    include Azu::Request

    # A branch name or a full commit id; blank for the tip of the review's branch.
    getter head : String = ""

    validate head, size: 0..255
  end
end
