module Vintage
  # For the endpoints that take the form of the conflicts page.
  module ConflictAnswers
    # A choice and the lines beside it, by the key of their conflict. Keys come from the browser: `Conflicts::Draft`
    # ignores those that are not a conflict of the review. Whoever takes the model's proposal takes its lines as an edit.
    private def given(review : Review, reading : Conflicts::Reading) : Hash(String, {String, String})
      proposals = nil.as(Hash(String, Conflicts::Suggest::Proposal)?)
      params.form.each_with_object({} of String => {String, String}) do |(name, value), found|
        key = name.lchop?("choice-") || next
        if value == Conflicts::Suggest::CHOICE
          proposals ||= Conflicts::Suggest.proposals(Conflicts::Suggest.of(review, reading))
          proposals[key]?.try { |proposal| found[key] = {Conflicts::Answer::EDIT, proposal.lines} }
        else
          found[key] = {value, (params.form["lines-#{key}"]? || "")[0, Conflicts::Answer::MOST]}
        end
      end
    end
  end
end
