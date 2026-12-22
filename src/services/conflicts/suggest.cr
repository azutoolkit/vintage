module Vintage
  module Conflicts
    # How a model would resolve a review's conflicts, for a person who asked, in a repository whose owner switched the
    # model check on. It informs: a proposal is one more choice on the conflicts page, never the one that is filled in,
    # and nobody but a person takes it.
    #
    # Both sides were written by the repository's authors, who can try to talk a model round. What goes out is only what
    # `Visibility.nobody` sees; what comes back is untrusted text, kept only for a conflict that was sent.
    module Suggest
      # The choice of the form that takes the proposal.
      CHOICE = "suggested"
      # Characters of the conflicts in one question; past it nothing is sent.
      LIMIT = 200_000
      # Characters of the lines and of the reason of one proposal.
      LINES  = 50_000
      REASON =    400
      # Lines sent of what stands before and after a conflict.
      AROUND = 8
      # A question whose worker died may be asked again after this.
      LOST = 15.minutes

      record Proposal, lines : String, reason : String do
        include JSON::Serializable
      end

      # One conflict of a file that may be sent, with the lines around it.
      record Sent, key : String, path : String, region : Region, above : String, below : String, sources : Array(Evidence::Source)

      # Whether a person may ask in this repository.
      def self.offered?(organization : Organization, repository : Repository) : Bool
        repository.model_check && Invariants::Config.set?(organization)
      end

      # The one about the commits `reading` shows.
      def self.of(review : Review, reading : Reading) : ConflictSuggestion?
        ConflictSuggestion.find_by(review_id: review.id.not_nil!, head_sha: reading.head, target_sha: reading.target)
      end

      def self.proposals(row : ConflictSuggestion?) : Hash(String, Proposal)
        row ? Hash(String, Proposal).from_json(row.answers) : {} of String => Proposal
      end

      # Asks about the commits `reading` shows. Nothing is sent again while a question is open or once it was answered.
      def self.request(review : Review, reading : Reading) : Nil
        id = VintageDB.exec_query do |connection|
          connection.query_one?("INSERT INTO conflict_suggestions (review_id, head_sha, target_sha, created_at, updated_at) " \
                                "VALUES ($1, $2, $3, $4, $4) ON CONFLICT (review_id, head_sha, target_sha) " \
                                "DO UPDATE SET state = 'pending', reason = NULL, updated_at = $4 " \
                                "WHERE conflict_suggestions.state = 'failed' OR (conflict_suggestions.state = 'pending' AND conflict_suggestions.updated_at < $5) " \
                                "RETURNING id",
            review.id.not_nil!, reading.head, reading.target, Time.utc, Time.utc - LOST, as: Int64)
        end
        Background.suggest_resolution(id) if id
      end

      def self.run(id : Int64) : Nil
        row = ConflictSuggestion.find_by(id: id, state: ConflictSuggestion::PENDING) || return
        review = Review.find?(row.review_id) || return
        repository = Repository.find?(review.repository_id) || return
        organization = Organization.find?(review.organization_id) || return
        row.reason = answer(row, review, repository, organization)
        row.state = row.reason ? ConflictSuggestion::FAILED : ConflictSuggestion::DONE
        row.save!
        Live.review(review, "suggestion")
      end

      # Fills `row` in; returns why there is no proposal, or nil.
      private def self.answer(row : ConflictSuggestion, review : Review, repository : Repository, organization : Organization) : String?
        return "The model check was switched off before the model was asked." unless repository.model_check
        chosen = Invariants::Config.for(organization) || return "The organization's key was removed before the model was asked."
        row.provider, row.model = chosen.provider.name, chosen.model
        nobody = Repositories::Visibility.nobody(organization)
        reading = Reading.new(review, repository, nobody)
        return "The review or #{review.base_ref} moved before the model was asked." unless {reading.head, reading.target} == {row.head_sha, row.target_sha}
        sent = sent(reading)
        return "Every file that conflicts is hidden from someone or has no lines to show, so nothing was sent." if sent.empty?
        return "These conflicts are too long to send, so nothing was sent." if sent.sum { |entry| size(entry) } > LIMIT

        said = Invariants.ask(chosen, SuggestPrompt.build(review, sent, ->(text : String) { nobody.scrub(repository, text) }))
        found = read(said.text, sent)
        Invariants::Config.worked(organization)
        row.model = said.model.presence || chosen.model
        row.input_tokens, row.output_tokens = said.input_tokens, said.output_tokens
        return "The model proposed nothing that can be used." if found.empty?
        row.answers = found.to_json
        nil
      rescue ex : Invariants::Rejected
        Invariants::Config.failed(organization, ex.message || "The key was not accepted.")
        ex.message
      rescue ex : Invariants::Declined | Invariants::Unavailable | Invariants::Unusable
        ex.message || "The provider gave no answer."
      rescue Secrets::Error
        "The stored key can no longer be opened. An owner can enter it again."
      end

      private def self.sent(reading : Reading) : Array(Sent)
        reading.files.flat_map do |file|
          parts = file.merged.parts
          number = -1
          parts.map_with_index do |part, index|
            next unless part.is_a?(Region)
            number += 1
            above = index > 0 ? parts[index - 1].as?(String) : nil
            below = parts[index + 1]?.as?(String)
            Sent.new(file.keys[number], file.merged.path, part, (above || "").lines(chomp: false).last(AROUND).join,
              (below || "").lines(chomp: false).first(AROUND).join, file.evidence[number].sources)
          end.compact
        end
      end

      private def self.size(entry : Sent) : Int32
        entry.above.size + entry.below.size + entry.region.before.size + entry.region.main.size + entry.region.change.size
      end

      # The proposals in a provider's text, by the key of their conflict. One for a conflict that was not sent, with
      # conflict markers in it, or longer than a proposal may be is dropped; it is never cut, which would change it.
      def self.read(text : String, sent : Array(Sent)) : Hash(String, Proposal)
        first, last = text.index('{'), text.rindex('}')
        raise Invariants::Unusable.new("The answer was not the JSON that was asked for.") unless first && last && last > first
        found = {} of String => Proposal
        JSON.parse(text[first..last])["resolutions"].as_a.each do |entry|
          entry.as_h? || next
          number = entry["conflict"]?.try(&.as_i64?) || next
          lines = entry["lines"]?.try(&.as_s?) || next
          conflict = (sent[number - 1]? if 1 <= number <= sent.size) || next
          next if lines.size > LINES || lines.includes?('\0') || lines.matches?(/^(<{7}|>{7})( |$)/m)
          found[conflict.key] ||= Proposal.new(lines, Invariants.clean(entry["reason"]?.try(&.as_s?) || "", REASON))
        end
        found
      rescue JSON::ParseException | TypeCastError | KeyError
        raise Invariants::Unusable.new("The answer was not the JSON that was asked for.")
      end
    end
  end
end
