module Vintage
  module Proofs
    # Decides what a proof's commits showed, once CI has said enough. The only place a proof ends.
    class Step
      def initialize(@host : Hosts::Host = Hosts.current)
      end

      def run(proof : Proof, now : Time = Time.utc) : Nil
        return unless proof.state == Proof::TESTING
        repository = Repository.find?(proof.repository_id) || return
        merged = proof.with_sha.try { |sha| Landing::Checks.verdict(repository, sha) } || Landing::Checks::Verdict::None
        without = proof.without_sha.try { |sha| Landing::Checks.verdict(repository, sha) }

        if without && without.passed?
          finish(proof, Proof::UNPROVED, Words.passes_without, repository)
        elsif merged.failed?
          finish(proof, Proof::UNPROVED, Words.fails_with(said(repository, proof.with_sha.not_nil!)), repository)
        elsif merged.passed? && (without.nil? || without.failed?)
          finish(proof, Proof::PROVED, Words.proved(proof), repository)
        elsif now - (proof.updated_at || proof.created_at || now) >= Landing::Orchestrator.timeout
          minutes = Landing::Orchestrator.timeout.total_minutes.to_i
          waiting = proof.with_sha.not_nil!
          silent = merged.none? && (without.nil? || without.none?)
          finish(proof, Proof::UNPROVED, silent ? Landing::Failure.no_checks(waiting, minutes) : Landing::Failure.slow(waiting, minutes), repository)
        end
      end

      # Ends a proof that is still running. Its branches go; its commits stay pinned in the mirror.
      def self.finish(proof : Proof, state : String, reason : String, repository : Repository? = nil,
                      host : Hosts::Host = Hosts.current) : Nil
        changed = Proof.where(id: proof.id.not_nil!, state: Proof::LIVE)
          .update_all(state: state, reason: reason, finished_at: Time.utc, updated_at: Time.utc)
        return if changed.zero?
        proof.state = state
        proof.reason = reason
        review = Review.find?(proof.review_id) || return
        repository ||= Repository.find?(proof.repository_id) || return
        unpublish(proof, review, repository, host)
        Live.review(review, "proof")
        if state == Proof::UNPROVED
          Agents::Tasks.repair(review, AgentTask::PROOF, Words.repair(review, reason))
          Notify.unproved(review, proof)
        elsif state == Proof::PROVED
          # The proof may be what the policy was still waiting for.
          Revision.find?(proof.revision_id).try { |revision| Notify.approved(review, revision) }
        end
        Landing::Queue.consider(review)
      end

      def finish(proof : Proof, state : String, reason : String, repository : Repository) : Nil
        Step.finish(proof, state, reason, repository, @host)
      end

      private def self.unpublish(proof : Proof, review : Review, repository : Repository, host : Hosts::Host) : Nil
        revision = Revision.find?(proof.revision_id) || return
        organization = Organization.find?(review.organization_id) || return
        mirror = Git::Mirror.for(repository)
        return unless mirror.exists?
        remote = host.remote(organization, repository)
        %w[with without].each { |side| mirror.unpublish(remote, Proofs.branch(review, revision, side)) }
      rescue ex : Git::Error | GitHub::Error
        Log.warn { "Proof #{proof.id}: its branches stay: #{ex.message}" }
      end

      private def said(repository : Repository, sha : String) : Array(String)
        Landing::Checks.of(repository, sha).select { |check| check.state == Check::FAILED }.map do |check|
          check.summary.presence.try { |summary| "#{check.name}: #{summary.rchop('.')}" } || check.name
        end
      end
    end
  end
end
