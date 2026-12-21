module Vintage
  struct Threads::CreateRequest
    include Azu::Request

    # The number of the revision on screen, and for a thread about a line: the file, `new` or `old`, the line.
    getter revision : String = ""
    getter path : String = ""
    getter side : String = "new"
    getter line : String = ""
    getter body : String = ""
    # `instruct` hands the comment to the review's agent as work to do; `draft` keeps it for the author's batch.
    getter mode : String = ""

    validate revision, size: 1..9
    validate path, size: 0..1024
    validate side, size: 0..3
    validate line, size: 0..9
    validate body, max_bytes: 40_000
    validate mode, size: 0..12
  end
end
