require "digest/sha256"

module Vintage
  module Revisions
    # What the policy asks of a revision, kept on the revision and worked out again when the organization's
    # policy, the classifier, the intent check's findings or the engine has changed since.
    module Judge
      def self.refresh(revision : Revision, organization : Organization, review : Review) : Policy::Requirements
        Intent.refresh(revision, review)
        revert = revert?(revision, review)
        digest = digest(revision, organization, revert)
        if revision.policy_digest == digest && (stored = Policy::Requirements.read(revision.requirements))
          return stored
        end

        requirements = evaluate(revision, organization, revert)
        json = requirements.to_json
        Revision.where(id: revision.id.not_nil!).update_all(requirements: json, policy_digest: digest)
        revision.requirements = json
        revision.policy_digest = digest
        requirements
      end

      # Whether `revision` is the revert Vintage built: its head is exactly that commit. Anything pushed onto the
      # branch afterwards is judged like any change.
      def self.revert?(revision : Revision, review : Review) : Bool
        built = review.revert_commit
        !built.nil? && revision.review_id == review.id && revision.head_sha == built
      end

      def self.evaluate(revision : Revision, organization : Organization, revert : Bool = false) : Policy::Requirements
        problems = [] of String
        default = document(organization.policy) do |invalid|
          problems << "#{organization.login}'s default policy could not be used (#{reasons(invalid)}). The built-in default applies."
        end
        own = document(revision.repository_policy, repository: true) do |invalid|
          problems << "This repository's #{Policy::REPOSITORY_FILE} could not be used (#{reasons(invalid)}). Only #{organization.login}'s rules apply."
        end
        beyond = Intent.findings(revision).map(&.path).to_set
        files = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all.map do |file|
          Policy::Engine::Subject.new(file.path, Semantic::Tag.split(file.tags), file.additions + file.deletions,
            beyond.includes?(file.path))
        end
        Policy::Engine.evaluate(default || Policy::Document.empty, own, files, problems, revert)
      end

      private def self.document(text : String?, repository : Bool = false, & : Policy::Invalid ->) : Policy::Document?
        Policy::Document.parse(text, repository)
      rescue ex : Policy::Invalid
        yield ex
        nil
      end

      private def self.reasons(invalid : Policy::Invalid) : String
        invalid.problems.first(2).join("; ")
      end

      private def self.digest(revision : Revision, organization : Organization, revert : Bool) : String
        Digest::SHA256.hexdigest("#{Policy::Engine::VERSION}\0#{revision.classified}\0#{Intent.digest(revision)}\0#{organization.policy}\0#{revision.repository_policy}\0#{revert}")
      end
    end
  end
end
