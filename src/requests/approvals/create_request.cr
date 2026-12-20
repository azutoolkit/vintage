module Vintage
  struct Approvals::CreateRequest
    include Azu::Request

    # The number of the revision the person read. An approval is refused when a newer one has arrived.
    getter revision : String = ""

    # "1" when the person ticked that they read what the revision does beyond its review's words. Asked for only
    # when the intent check found something (`Reviews::Approve.flagged?`).
    getter acknowledged : String = ""

    validate revision, size: 1..9
    validate acknowledged, size: 0..1
  end
end
