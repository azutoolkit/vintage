require "digest/sha256"
require "./words"

module Vintage
  # Compares what a review says it does with what its revision changes, by rules: the classifier's tags, the paths
  # and the review's own words. It finds what goes beyond what the review says; it never says a change is right.
  #
  # A finding only tightens: the revision gets no trust and no counted agent approvals, and a policy rule can ask
  # for more with `when: beyond_intent: true`. The rules:
  #
  # 1. A title or intent that says the change is mechanical (a typo, docs, comments, formatting, tests, a
  #    dependency bump, regenerated files) and says it does nothing else: every file with logic, public API or
  #    security-sensitive changes is beyond it.
  # 2. A security-sensitive file is beyond what the review says unless its words talk about security, a claim
  #    points at the file, or they name the file.
  # 3. A file that changes the public API is beyond it unless its words talk about an API, a claim points at the
  #    file, or they name the file.
  module Intent
    # Raise this when the rules or the word lists change: revisions checked by an older version are checked again.
    VERSION = 1

    # At most this many findings are kept for one revision.
    MAX = 50

    record Finding, path : String, tag : String, sentence : String do
      include JSON::Serializable
    end

    # What the review says: its title, intent and reason, and each claim with the path it points at.
    record Said, title : String, intent : String, why : String, claims : Array({String, String?}) = [] of {String, String?}

    # One changed file: its path and the classifier's tags.
    record Changed, path : String, tags : Array(String)

    SEVERE = [Semantic::Tag::SECURITY, Semantic::Tag::API, Semantic::Tag::LOGIC]

    def self.check(said : Said, files : Array(Changed)) : Array(Finding)
      return [] of Finding if said.title.strip.empty? && said.intent.strip.empty?
      scope = mechanical(said)
      text = [said.title, said.intent, said.why, said.claims.map(&.[0]).join(" ")].join(" ").downcase
      words = Words.of(text)
      found = [] of Finding
      files.each do |file|
        break if found.size >= MAX
        tag = SEVERE.find { |severe| file.tags.includes?(severe) } || next
        if scope
          found << Finding.new(file.path, tag, "The review says it #{scope}, but #{file.path} #{changes(tag)}.")
          next
        end
        next if named?(file.path, text, words) || claimed?(file.path, said.claims)
        if file.tags.includes?(Semantic::Tag::SECURITY) && !Words.any?(words, Words::SECURITY)
          found << Finding.new(file.path, Semantic::Tag::SECURITY,
            "The review does not say it touches security, but #{file.path} #{changes(Semantic::Tag::SECURITY)}.")
        elsif file.tags.includes?(Semantic::Tag::API) && !Words.any?(words, Words::API)
          found << Finding.new(file.path, Semantic::Tag::API,
            "The review does not say it changes an API, but #{file.path} #{changes(Semantic::Tag::API)}.")
        end
      end
      found
    end

    # How the review's title and intent say the change is mechanical ("fixes a typo"), or nil when they do not.
    def self.mechanical(said : Said) : String?
      tokens = "#{said.title} #{said.intent}".downcase.scan(/[a-z0-9]+/).map(&.[0])
      words = tokens.to_set
      behaviour = words.select do |word|
        one = Set{word}
        Words.any?(one, Words::BEHAVIOUR) || Words.any?(one, Words::SECURITY) || Words.any?(one, Words::API)
      end
      behaviour.reject! { |word| word.starts_with?("fix") } if Words.any?(words, Words::FIXES)
      return unless behaviour.empty?
      tokens.each { |token| Words::MECHANICAL[token]?.try { |phrase| return phrase } }
      tokens.each { |token| Words::MECHANICAL[token.rchop('s')]?.try { |phrase| return phrase } if token.size > 3 && token.ends_with?('s') }
      nil
    end

    # What a file of `tag` does, at the end of a finding's sentence.
    def self.changes(tag : String) : String
      case tag
      when Semantic::Tag::SECURITY then "changes security-sensitive code"
      when Semantic::Tag::API      then "changes the public API"
      else                              "changes logic"
      end
    end

    # Whether the review's words name the file: its path, its file name, or its name without the extension.
    private def self.named?(path : String, text : String, words : Set(String)) : Bool
      lower = path.downcase
      base = File.basename(lower)
      stem = base.split('.').first
      text.includes?(lower) || (base.includes?('.') && text.includes?(base)) || (stem.size > 2 && words.includes?(stem))
    end

    private def self.claimed?(path : String, claims : Array({String, String?})) : Bool
      claims.any? { |_, pointed| pointed.try { |given| path == given || path.ends_with?("/#{given}") } || false }
    end

    # The stored findings of `revision`, empty when none were found or it has not been checked.
    def self.findings(revision : Revision) : Array(Finding)
      json = revision.intent_findings.presence || return [] of Finding
      Array(Finding).from_json(json)
    rescue JSON::ParseException
      [] of Finding
    end

    def self.beyond?(revision : Revision) : Bool
      !findings(revision).empty?
    end

    # Checks `revision` against what `review` says now, when it has not been checked by this version of the rules
    # since the review's words or its tags last changed.
    def self.refresh(revision : Revision, review : Review) : Array(Finding)
      return findings(revision) unless revision.ready? && revision.intent_checked != VERSION
      claims = Claim.where(review_id: review.id.not_nil!).order(position: :asc).all.map { |claim| {claim.body, claim.path} }
      files = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all.map do |file|
        Changed.new(file.path, Semantic::Tag.split(file.tags))
      end
      found = check(Said.new(review.title, review.intent, review.why, claims), files)
      json = found.empty? ? nil : found.to_json
      # Not `save!`: checking a revision is not a change to it, so `updated_at` stays.
      Revision.where(id: revision.id.not_nil!).update_all(intent_findings: json, intent_checked: VERSION)
      revision.intent_findings = json
      revision.intent_checked = VERSION
      found
    end

    # The review's words have changed: its revisions are checked again when next read.
    def self.stale(review : Review) : Nil
      Revision.where(review_id: review.id.not_nil!).update_all(intent_checked: 0)
    end

    # A digest of the findings, for `Revisions::Judge`: the requirements are worked out again when they change.
    def self.digest(revision : Revision) : String
      "#{VERSION}:#{Digest::SHA256.hexdigest(revision.intent_findings || "")}"
    end
  end
end
