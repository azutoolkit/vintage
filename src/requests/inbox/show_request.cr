module Vintage
  struct Inbox::ShowRequest
    include Azu::Request

    # Show one repository's reviews only (its name).
    getter repository : String = ""

    validate repository, size: 0..100
  end
end
