require "digest/sha256"
require "./providers"
require "./config"
require "./prompt"
require "./client"
require "./anthropic"
require "./chat_completions"

module Vintage
  # The model check: a new revision is read by a model against the repository's `INVARIANTS.md`, where an owner
  # switched that on and gave the organization a key.
  #
  # It informs and decides nothing. The diff is written by the change's author, who can try to talk a model
  # round, so no approval, trust or landing ever follows from what it says. Files the organization hides from
  # anyone are never sent, which is also why its answer can be shown to everyone who reads the review.
  module Invariants
    FILE         = "INVARIANTS.md"
    FILE_LIMIT   =  65_536
    PATCH_LIMIT  = 400_000
    MAX_FINDINGS =      20
    ATTEMPTS     =       3
    SEVERITIES   = %w[high medium low]

    record Finding, invariant : String, path : String, line : Int32, severity : String, sentence : String do
      include JSON::Serializable
    end

    record Reading, summary : String, findings : Array(Finding)

    class_property client : Client = Http.new
    # The wait before asking a busy provider again. The specs do not wait.
    class_property pause : Proc(Int32, Nil) = ->(attempt : Int32) { sleep (attempt * 5).seconds }

    # A busy provider is asked again, a few times; anything else is final.
    def self.ask(chosen : Config::Chosen, prompt : Prompt) : Answer
      attempt = 1
      loop do
        return client.ask(chosen, prompt)
      rescue ex : Unavailable
        raise ex if attempt >= ATTEMPTS
        pause.call(attempt)
        attempt += 1
      end
    end

    # A revision was read from Git: hand it to the model where the repository asks for that.
    def self.consider(review : Review, revision : Revision, repository : Repository, organization : Organization) : Nil
      return unless repository.model_check && Config.set?(organization)
      return if InvariantCheck.where(revision_id: revision.id.not_nil!).exists?
      InvariantCheck.new(review.id.not_nil!, revision.id.not_nil!).save!
      Background.model_check(revision.id.not_nil!)
    end

    # What the model is told the change is for, as a digest.
    def self.said(review : Review) : String
      Digest::SHA256.hexdigest({review.title, review.intent, review.why}.join('\u{0}'))
    end

    # The review says something else than what `revision` was read with (its author described the change after
    # Vintage had noticed the push): the model reads it again, so its summary is about what the review says now.
    def self.redescribed(review : Review, revision : Revision) : Nil
      check = of(revision) || return
      was = check.described || return
      return if check.pending? || was == said(review)
      InvariantCheck.where(id: check.id.not_nil!).update_all(state: InvariantCheck::PENDING, reason: nil, summary: nil,
        findings: nil, described: nil, updated_at: Time.utc)
      Background.model_check(revision.id.not_nil!)
      Live.review(review, "model")
    end

    def self.of(revision : Revision) : InvariantCheck?
      InvariantCheck.find_by(revision_id: revision.id.not_nil!)
    end

    def self.findings(check : InvariantCheck) : Array(Finding)
      json = check.findings.presence || return [] of Finding
      Array(Finding).from_json(json)
    rescue JSON::ParseException
      [] of Finding
    end

    # Reads a provider's text as the answer that was asked for. Nothing in it is trusted: a finding about a file
    # that was not sent is dropped, and every text is bounded.
    def self.reading(text : String, sent : Set(String)) : Reading
      first, last = text.index('{'), text.rindex('}')
      raise Unusable.new("The answer was not the JSON that was asked for.") unless first && last && last > first
      doc = JSON.parse(text[first..last])
      summary = clean(doc["summary"]?.try(&.as_s?) || "", 1_500)
      findings = (doc["findings"]?.try(&.as_a?) || [] of JSON::Any).compact_map { |entry| finding(entry, sent) }
      raise Unusable.new("The answer had neither a summary nor a finding.") if summary.empty? && findings.empty?
      Reading.new(summary, findings.first(MAX_FINDINGS))
    rescue JSON::ParseException | TypeCastError
      raise Unusable.new("The answer was not the JSON that was asked for.")
    end

    private def self.finding(entry : JSON::Any, sent : Set(String)) : Finding?
      return unless entry.as_h?
      path = (entry["path"]?.try(&.as_s?) || "").strip.lchop("b/")
      return unless path.empty? || sent.includes?(path)
      sentence = clean(entry["sentence"]?.try(&.as_s?) || "", 500)
      return if sentence.empty?
      severity = entry["severity"]?.try(&.as_s?) || ""
      line = entry["line"]?.try(&.as_i64?) || 0_i64
      Finding.new(clean(entry["invariant"]?.try(&.as_s?) || "", 200), path, line.clamp(0_i64, 10_000_000_i64).to_i32,
        SEVERITIES.includes?(severity) ? severity : "low", sentence)
    end

    # A provider's text for a page: bounded, and without control characters.
    def self.clean(text : String, max : Int32) : String
      text.gsub(/[\x00-\x08\x0B-\x1F\x7F]/, ' ').strip[0, max]
    end

    # One revision's check, from the row `consider` wrote to its final state.
    class Check
      def run(revision_id : Int64) : Nil
        check = InvariantCheck.find_by(revision_id: revision_id, state: InvariantCheck::PENDING) || return
        revision = Revision.find?(revision_id) || return
        review = Review.find?(revision.review_id) || return
        repository = Repository.find?(review.repository_id) || return
        organization = Organization.find?(review.organization_id) || return
        read(check, revision, review, repository, organization)
        Live.review(review, "model")
      end

      private def read(check : InvariantCheck, revision : Revision, review : Review, repository : Repository,
                       organization : Organization) : Nil
        return finish(check, InvariantCheck::SKIPPED, "The model check was switched off before this revision was read.") unless repository.model_check
        chosen = Config.for(organization) ||
                 return finish(check, InvariantCheck::SKIPPED, "The organization's key was removed before this revision was read.")
        check.provider = chosen.provider.name
        check.model = chosen.model
        base, head = revision.base_sha, revision.head_sha
        return finish(check, InvariantCheck::SKIPPED, "This revision was not read from Git.") unless revision.ready? && base && head
        if Semantic::Risk.from(revision.risk).low?
          return finish(check, InvariantCheck::SKIPPED, "The classifier found only mechanical changes, so nothing was sent.")
        end
        if revision.truncated
          return finish(check, InvariantCheck::TOO_LARGE, "This change is too large to send whole, so nothing was sent.")
        end

        mirror = Git::Mirror.for(repository)
        invariants = begin
          mirror.file(base, FILE, limit: FILE_LIMIT)
        rescue Git::TooLarge
          return finish(check, InvariantCheck::TOO_LARGE, "#{FILE} is larger than #{FILE_LIMIT // 1024} KB, so nothing was sent.")
        end
        if invariants.nil? || invariants.strip.empty?
          return finish(check, InvariantCheck::SKIPPED, "#{repository.full_name} has no #{FILE} at this change's base commit.")
        end

        nobody = Repositories::Visibility.nobody(organization)
        files = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all
        sent = files.select { |file| nobody.visible?(repository, file.path, file.old_path) }
        check.files_sent = sent.size
        check.files_left_out = files.size - sent.size
        if sent.empty?
          return finish(check, InvariantCheck::SKIPPED, "Every file of this change is hidden from someone, so nothing was sent.")
        end
        paths = check.files_left_out.zero? ? [] of String : sent.flat_map { |file| [file.path, file.old_path].compact }.uniq!
        patch = begin
          mirror.diff_patch(base, head, paths, limit: PATCH_LIMIT)
        rescue Git::TooLarge
          return finish(check, InvariantCheck::TOO_LARGE, "The diff is larger than #{PATCH_LIMIT // 1000} KB, so nothing was sent.")
        end

        answer = described(check, review) do |told|
          Invariants.ask(chosen, Prompt.build(nobody.scrub(repository, told.title), nobody.scrub(repository, told.intent),
            nobody.scrub(repository, told.why), invariants, patch, sent.size, check.files_left_out))
        end
        reading = Invariants.reading(answer.text, sent.map(&.path).to_set)
        Config.worked(organization)
        check.model = answer.model.presence || chosen.model
        check.input_tokens = answer.input_tokens
        check.output_tokens = answer.output_tokens
        check.summary = reading.summary
        check.findings = reading.findings.empty? ? nil : reading.findings.to_json
        finish(check, InvariantCheck::DONE, nil)
      rescue ex : Declined
        finish(check, InvariantCheck::REFUSED, ex.message)
      rescue ex : Rejected
        Config.failed(organization, ex.message || "The key was not accepted.")
        finish(check, InvariantCheck::FAILED, ex.message)
      rescue ex : Unavailable | Unusable
        finish(check, InvariantCheck::FAILED, ex.message)
      rescue ex : Secrets::Error
        finish(check, InvariantCheck::FAILED, "The stored key can no longer be opened. An owner can enter it again.")
      rescue ex : Git::Error
        Log.error { "Model check of revision #{revision.id}: #{ex.message}" }
        finish(check, InvariantCheck::FAILED, "Vintage could not read this change from Git.")
      end

      # Asks with what the review says. When it says something else by the time the answer is back, that answer
      # is about a description nobody reads any more: it is asked once more, with the new one.
      private def described(check : InvariantCheck, review : Review, & : Review -> Answer) : Answer
        check.described = Invariants.said(review)
        answer = yield review
        fresh = Review.find?(review.id.not_nil!) || return answer
        return answer if Invariants.said(fresh) == check.described
        check.described = Invariants.said(fresh)
        yield fresh
      end

      private def finish(check : InvariantCheck, state : String, reason : String?) : Nil
        check.state = state
        check.reason = reason.try(&.[0, 500])
        check.save!
      end
    end
  end
end
