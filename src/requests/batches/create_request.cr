module Vintage
  struct Batches::CreateRequest
    include Azu::Request

    # What the reviewer says about the change as a whole; posted as the batch's first thread.
    getter summary : String = ""
    # `agent` sends the comments to the review's agent as one piece of work, `post` only posts them,
    # `discard` throws the drafts away.
    getter action : String = "post"
    getter revision : String = ""

    validate summary, max_bytes: 40_000
    validate action, size: 0..12
    validate revision, size: 0..9
  end
end
