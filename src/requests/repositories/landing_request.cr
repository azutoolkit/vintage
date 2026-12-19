module Vintage
  struct Repositories::LandingRequest
    include Azu::Request

    # "on" when the box is ticked; a browser sends nothing for an empty one.
    getter landing : String = ""
    # `checks` waits for CI on the commit that would land, `none` does not.
    getter ci : String = "checks"
    # Names of the checks that must pass, one per line.
    getter required_checks : String = ""

    validate ci, in: ["checks", "none"]
    validate required_checks, max_bytes: 2_000
  end
end
