module Vintage
  struct Search::ShowRequest
    include Azu::Request

    # What to search for.
    getter q : String = ""
    # A repository's name, to search only that one.
    getter repo : String = ""
    # A glob that keeps the search to matching paths.
    getter path : String = ""
    # A review's number: search its repository at the review's head commit.
    getter review : String = ""
    # Switches, each on when not blank.
    getter regex : String = ""
    getter exact : String = ""
    getter word : String = ""

    validate q, max_bytes: 1000
    validate repo, max_bytes: 200
    validate path, max_bytes: 400
    validate review, max_bytes: 12
    validate regex, max_bytes: 4
    validate exact, max_bytes: 4
    validate word, max_bytes: 4
  end
end
