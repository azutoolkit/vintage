module Vintage
  struct Inbox::ShowRequest
    include Azu::Request

    # Show one repository's reviews only (its name).
    getter repository : String = ""
    # Which view: "needs" (the viewer can approve it now), "mine" (theirs and their agents'), or everything.
    getter show : String = ""
    # Set by the page script when it refreshes the list of an open page.
    getter live : String = ""

    validate repository, size: 0..100
    validate live, size: 0..1
    validate show, size: 0..10
  end
end
