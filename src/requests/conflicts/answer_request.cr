module Vintage
  # The answers of the conflicts page. Each conflict on it adds two fields of its own, `choice-<key>` and
  # `lines-<key>` (`Conflicts::Answers`).
  struct Conflicts::AnswerRequest
    include Azu::Request

    # The commits the page showed merged.
    getter head : String = ""
    getter target : String = ""

    validate head, presence: true, match: /\A[0-9a-f]{40,64}\z/
    validate target, presence: true, match: /\A[0-9a-f]{40,64}\z/
  end
end
