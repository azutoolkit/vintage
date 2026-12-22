module Vintage
  module Conflicts
    # Merges the revisions under review into their target branches, in memory, and keeps what came of it. Safe to
    # repeat: a pair of commits that was merged before is not merged again.
    class Detect
      # Fetches the repository and looks at all of its open reviews: its branches moved.
      def self.run(repository_id : Int64, host : Hosts::Host = Hosts.current) : Nil
        repository = Repository.find?(repository_id) || return
        return unless repository.state == Repository::ACTIVE
        organization = Organization.find?(repository.organization_id) || return
        Git::Mirror.for(repository).fetch(host.remote(organization, repository))
        new(repository).all
      end

      # Whether an open review is for `branch`, so that a push to it is worth a look.
      def self.wanted?(repository : Repository, branch : String) : Bool
        Review.where(repository_id: repository.id.not_nil!, base_ref: branch, status: Review::OPEN).exists?
      end

      # The mirror is read as it is: the caller has just fetched it.
      def initialize(@repository : Repository)
        @mirror = Git::Mirror.for(@repository)
      end

      def all : Nil
        Review.where(repository_id: @repository.id.not_nil!, status: Review::OPEN).order(id: :asc).all.each { |review| check(review) }
      end

      # A review that cannot be checked stays as it was: this never fails what asked for it.
      def check(review : Review) : Nil
        revision = Landing::Queue.target(review) || return
        head = revision.head_sha || return
        target = @mirror.branch(review.base_ref) || return
        known = ReviewConflict.find_by(review_id: review.id.not_nil!)
        return if known && known.revision_id == revision.id && known.target_sha == target

        found = @mirror.merge(target, head).conflicts
        store(review, revision, target, found)
        before = known && known.revision_id == revision.id ? known.files : [] of String
        return if found == before
        Live.review(review, "conflict")
        Notify.conflicts(review, revision, found) unless found.empty?
      rescue ex : Git::Error
        Log.warn { "conflicts: #{review.label} of #{@repository.full_name} was not checked (#{ex.logged})" }
      end

      private def store(review : Review, revision : Revision, target : String, paths : Array(String)) : Nil
        now = Time.utc
        VintageDB.insert.into(:review_conflicts)
          .values(review_id: review.id.not_nil!, revision_id: revision.id.not_nil!, target_sha: target,
            state: paths.empty? ? ReviewConflict::CLEAN : ReviewConflict::CONFLICT, paths: paths.to_json,
            created_at: now, updated_at: now)
          .on_conflict(:review_id)
          .do_update(:revision_id, :target_sha, :state, :paths, :updated_at)
          .commit
      end
    end
  end
end
