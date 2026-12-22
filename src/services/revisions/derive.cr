module Vintage
  module Revisions
    # Reads one revision's change from Git: fetches the repository, resolves what the author named to commits,
    # diffs the head against its merge base with the target branch and stores the files and hunks.
    #
    # A revision ends `ready` or `failed` with a sentence a person can act on. Running it again is safe.
    class Derive
      # More files than this are not stored one by one.
      MAX_FILES = 3_000

      def initialize(@host : Hosts::Host = Hosts.current)
      end

      def run(revision_id : Int64) : Nil
        revision = Revision.find?(revision_id) || return
        return if revision.ready?
        review = Review.find?(revision.review_id) || return
        repository = Repository.find?(review.repository_id) || return
        organization = Organization.find?(review.organization_id) || return

        derive(revision, review, repository, organization)
      rescue ex : Failed
        fail(revision_id, ex.message || "The change could not be read")
      rescue ex : Git::Error | GitHub::Error | Diff::ParseError
        Log.error { "Revision #{revision_id}: #{ex.message} #{ex.is_a?(Git::Error) ? ex.detail : ""}" }
        fail(revision_id, explain(ex))
      end

      # A reason that is the author's to fix.
      private class Failed < Exception
      end

      private def derive(revision : Revision, review : Review, repository : Repository, organization : Organization) : Nil
        mirror = Git::Mirror.for(repository)
        remote = @host.remote(organization, repository)
        fetch(mirror, remote, repository)

        head = head(mirror, remote, revision.requested_ref)
        target = mirror.branch(review.base_ref) ||
                 raise Failed.new("#{repository.full_name} has no branch “#{review.base_ref}” to compare with")
        base = mirror.merge_base(target, head) ||
               raise Failed.new("This change shares no history with “#{review.base_ref}”")
        raise Failed.new("Everything on #{revision.requested_ref} is already in “#{review.base_ref}”") if base == head
        if kept = Revision.where(review_id: review.id.not_nil!, head_sha: head, state: Revision::READY).first?
          return merge(revision, kept, review, take_author: true) if repeats_a_notice?(revision, kept, review)
          return merge(revision, kept, review, take_author: false) if asked_for_the_branch?(revision, review)
          raise Failed.new("Commit #{head[0, 7]} is already a revision of #{review.label}")
        end

        files, truncated = changes(mirror, base, head)
        mirror.pin("reviews/#{review.id}/v#{revision.number}", head)
        revision.repository_policy = repository_policy(mirror, base)
        store(revision, review, base, head, files, truncated)
        requirements = Judge.refresh(revision, organization, review)
        Threads::Reanchor.new.run(review, revision, repository)
        Live.review(review, "revision")
        Notify.approval_needed(review, revision, organization)
        Agents::Reviewers.consider(review, revision, requirements)
        Proofs.start(review, revision)
        Invariants.consider(review, revision, repository, organization)
        Conflicts::Detect.new(repository).check(review)
        Landing::Queue.revised(review)
      end

      # One of the two was made by Vintage itself when it saw the push, the other by whoever submitted the
      # branch (or by a second notice of the same push). Nobody asked twice, so nothing failed.
      private def repeats_a_notice?(revision : Revision, kept : Revision, review : Review) : Bool
        Reviews::Submit.noticed?(review, kept) || Reviews::Submit.noticed?(review, revision)
      end

      # Someone asked for the tip of the review's branch ("Check for new commits") and it has not moved: there
      # is nothing new, so no revision is added and nothing failed.
      private def asked_for_the_branch?(revision : Revision, review : Review) : Bool
        revision.requested_ref == review.source_ref
      end

      # One commit is one revision: `revision` goes. `kept` belongs to whoever submitted it when they named
      # its commit after Vintage noticed it (`take_author`); a request for an unmoved branch leaves it as it was.
      private def merge(revision : Revision, kept : Revision, review : Review, take_author : Bool) : Nil
        id = revision.id.not_nil!
        VintageDB.transaction do
          AgentTask.where(result_revision_id: id).update_all(result_revision_id: kept.id.not_nil!)
          if take_author && !Reviews::Submit.noticed?(review, revision)
            Revision.where(id: kept.id.not_nil!).update_all(author_name: revision.author_name, updated_at: Time.utc)
          end
          Revision.where(id: id).delete_all
          Review.where(id: review.id.not_nil!, revision_count: revision.number).update_all(revision_count: revision.number - 1)
        end
        Review.find?(review.id.not_nil!).try do |fresh|
          Live.review(fresh, "revision")
          Invariants.redescribed(fresh, kept)
        end
      end

      # The repository's own rules as they were before this change: a change cannot loosen what judges it.
      private def repository_policy(mirror : Git::Mirror, base : String) : String?
        mirror.file(base, Policy::REPOSITORY_FILE)
      rescue Git::TooLarge
        Policy::Document::TOO_LARGE
      end

      private def fetch(mirror : Git::Mirror, remote : Git::Remote, repository : Repository) : Nil
        mirror.fetch(remote)
        fetched(repository, nil)
      rescue ex : Git::Error
        fetched(repository, explain(ex))
        raise ex
      end

      # Not `repository.update!`: inside CQL that name resolves to `CQL::Repository`, and the call does not compile.
      private def fetched(repository : Repository, error : String?) : Nil
        scope = Repository.where(id: repository.id.not_nil!)
        if error
          scope.update_all(fetch_error: error, updated_at: Time.utc)
        else
          scope.update_all(fetched_at: Time.utc, fetch_error: nil, updated_at: Time.utc)
        end
      end

      private def head(mirror : Git::Mirror, remote : Git::Remote, requested : String) : String
        if requested.matches?(Git::SHA)
          found = mirror.commit(requested)
          found ||= mirror.fetch_commit(remote, requested) ? requested : nil
          found || raise Failed.new("Commit #{requested[0, 7]} is not in this repository. Push it first")
        else
          mirror.branch(requested) || raise Failed.new("There is no branch “#{requested}”. Push it first")
        end
      end

      private def changes(mirror : Git::Mirror, base : String, head : String) : {Array(Diff::FileChange), Bool}
        listing = mirror.diff_listing(base, head)
        patch = begin
          mirror.diff_patch(base, head)
        rescue Git::TooLarge
          nil
        end
        files = Diff::Parser.parse(listing, patch)
        {files, patch.nil?}
      end

      private def store(revision : Revision, review : Review, base : String, head : String,
                        files : Array(Diff::FileChange), truncated : Bool) : Nil
        id = revision.id.not_nil!
        kept = files.first(MAX_FILES)
        results = Semantic::Classifier.classify(kept)
        VintageDB.transaction do
          RevisionFile.where(revision_id: id).delete_all
          kept.each_with_index do |file, position|
            record = RevisionFile.from(id, position, file)
            record.classified(results[position])
            record.save!
          end
          Classify.apply(revision, Classify.summary(kept, results))
          revision.head_sha = head
          revision.base_sha = base
          revision.files_count = files.size
          revision.additions = files.sum(&.additions)
          revision.deletions = files.sum(&.deletions)
          revision.truncated = truncated || files.size > MAX_FILES
          revision.state = Revision::READY
          revision.error = nil
          revision.save!
          review.touch
        end
      end

      private def fail(revision_id : Int64, message : String) : Nil
        Revision.where(id: revision_id).update_all(state: Revision::FAILED, error: message[0, 500], updated_at: Time.utc)
        Revision.find?(revision_id).try { |revision| Review.find?(revision.review_id).try { |review| Live.review(review, "revision") } }
      end

      private def explain(error : Exception) : String
        case error
        when Git::TooLarge    then "This change is too large to read"
        when Diff::ParseError then "Vintage could not read the diff Git produced"
        when GitHub::Error    then "GitHub did not let Vintage fetch this repository: #{error.message}"
        else                       "Vintage could not fetch this repository. Try again"
        end
      end
    end
  end
end
