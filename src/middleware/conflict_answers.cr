module Vintage
  # For the endpoints that take the form of the conflicts page.
  module ConflictAnswers
    # A choice and the lines beside it, by the key of their conflict. Keys come from the browser: `Conflicts::Draft`
    # ignores those that are not a conflict of the review.
    private def given : Hash(String, {String, String})
      params.form.each_with_object({} of String => {String, String}) do |(name, value), found|
        key = name.lchop?("choice-") || next
        found[key] = {value, (params.form["lines-#{key}"]? || "")[0, Conflicts::Answer::MOST]}
      end
    end
  end
end
