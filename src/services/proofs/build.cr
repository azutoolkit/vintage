module Vintage
  module Proofs
    # Makes the commits a proof is tested on and pushes them where CI runs: the default branch with the
    # change merged (`with`), and for a fix the default branch with only its tests (`without`). Safe to repeat:
    # a proof that is no longer being built is left alone.
    class Build
      def initialize(@host : Hosts::Host = Hosts.current)
      end

      def run(proof_id : Int64) : Nil
        proof = Proof.find?(proof_id) || return
        return unless proof.state == Proof::BUILDING
        revision = Revision.find?(proof.revision_id) || return
        review = Review.find?(proof.review_id) || return
        repository = Repository.find?(proof.repository_id) || return
        organization = Organization.find?(review.organization_id) || return
        build(proof, revision, review, repository, organization)
      rescue ex : Git::Error
        Log.error { "Proof #{proof_id}: #{ex.message} #{ex.detail}" }
        Proof.find?(proof_id).try { |found| Step.finish(found, Proof::UNPROVED, Words.could_not_build) }
      end

      private def build(proof : Proof, revision : Revision, review : Review, repository : Repository, organization : Organization) : Nil
        head = revision.head_sha || return Step.finish(proof, Proof::UNPROVED, Words.could_not_build)
        files = RevisionFile.where(revision_id: revision.id.not_nil!).all
        if reason = refusal(proof, files)
          return Step.finish(proof, Proof::UNPROVED, reason)
        end

        mirror = Git::Mirror.for(repository)
        remote = @host.remote(organization, repository)
        mirror.fetch(remote)
        target = mirror.branch(review.base_ref) || return Step.finish(proof, Proof::UNPROVED, Words.no_branch(review.base_ref))
        merge = mirror.merge(target, head)
        tree = merge.tree || return Step.finish(proof, Proof::UNPROVED, Words.conflicts(review.base_ref, merge.conflicts))

        merged = commit(mirror, tree, target, "#{review.label} v#{revision.number}, with the change")
        without = proof.fix? ? commit(mirror, mirror.overlay(target, head, proof.test_paths), target,
          "#{review.label} v#{revision.number}, only its tests") : nil

        {with: merged, without: without}.each do |side, sha|
          next unless sha
          mirror.pin("proofs/#{proof.id}/#{side}", sha)
          mirror.publish(remote, sha, Proofs.branch(review, revision, side.to_s))
        end
        Proof.where(id: proof.id.not_nil!, state: Proof::BUILDING)
          .update_all(with_sha: merged, without_sha: without, state: Proof::TESTING, updated_at: Time.utc)
        [without, merged].compact.each { |sha| @host.speculated(repository, mirror, sha) }
        Live.review(review, "proof")
        Proof.find?(proof.id.not_nil!).try { |testing| Step.new(@host).run(testing) }
      end

      # Why the revision cannot prove itself the way its review says, before anything is built.
      private def refusal(proof : Proof, files : Array(RevisionFile)) : String?
        if proof.fix?
          brought = files.reject { |file| file.change == Diff::Change::DELETED }.map(&.path).to_set
          missing = proof.test_paths.reject { |path| brought.includes?(path) }
          missing.empty? ? nil : Words.not_changed(missing)
        else
          touched = files.select { |file| file.path.matches?(Semantic::Classifier::TESTS) || file.old_path.try(&.matches?(Semantic::Classifier::TESTS)) }
          touched.empty? ? nil : Words.touches_tests(touched.map(&.path))
        end
      end

      private def commit(mirror : Git::Mirror, tree : String, parent : String, message : String) : String
        mirror.commit_tree(tree, [parent], "Vintage proof: #{message}\n", "Vintage", "vintage@users.noreply.github.com")
      end
    end
  end
end
