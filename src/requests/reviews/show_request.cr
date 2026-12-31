module Vintage
  struct Reviews::ShowRequest
    include Azu::Request

    # The revision to show (its number); the latest one that has been read when blank.
    getter rev : String = ""
    # With `rev`: show what changed from this revision to that one.
    getter from : String = ""
    # Show this file only, with all of its lines.
    getter file : String = ""
    # Set by the page script when it refreshes parts of an open page.
    getter live : String = ""

    # `split` or `unified`: how to draw the diff. Kept as the person's choice.
    getter view : String = ""
    # Show who last changed the lines of this file (its id).
    getter blame : String = ""
    # Which part of the page to open: `overview`, `diff` or `activity` (`place`).
    getter tab : String = ""

    validate view, size: 0..7
    validate blame, size: 0..18
    validate rev, size: 0..9
    validate from, size: 0..9
    validate file, size: 0..18
    validate live, size: 0..1
    validate tab, size: 0..20

    OVERVIEW = "overview"
    DIFF     = "diff"
    ACTIVITY = "activity"

    # The part to open. An address that says how to show the diff, or what to compare, is one for the diff; one
    # that names no part, or none there is, opens the overview.
    def place : String
      return tab if tab.in?(OVERVIEW, DIFF, ACTIVITY)
      [file, from, blame, view].all?(&.empty?) ? OVERVIEW : DIFF
    end
  end
end
