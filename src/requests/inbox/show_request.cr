module Vintage
  struct Inbox::ShowRequest
    include Azu::Request

    # Show one repository's reviews only (its name).
    getter repository : String = ""
    # Set by the page script when it refreshes the list of an open page.
    getter live : String = ""

    validate repository, size: 0..100
    validate live, size: 0..1
  end
end
