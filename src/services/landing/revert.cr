module Vintage
  module Landing
    # Opens a review that takes one commit back out of the default branch.
    #
    # The revert is built in the mirror (the commit's parent merged over the tip, with the commit as the base),
    # pushed to `vintage/revert/<commit>`, and reviewed and landed like any other change: it needs its
    # approvals and its checks. It is asked to land as soon as it has them.
    class Revert
      class Refused < Exception
      end

      WINDOW = 30
      # The branch a revert is pushed to, followed by the first 12 characters of the reverted commit.
      PREFIX = "vintage/revert/"

      def initialize(@organization : Organization, @repository : Repository, @host : Hosts::Host = Hosts.current)
        @mirror = Git::Mirror.for(@repository)
      end

      # Whoever asks for a revert: a person, or Vintage once a bisect has named the commit.
      BISECT = Reviews::Author.new(Review::USER, "vintage")

      def open(sha : String, user : User) : Review
        build(sha, Reviews::Author.user(user), user.handle) { |branch| why(sha, branch, user) }
      end

      # Opens the revert of the commit the branch started failing with, on nobody's request. `searched` says
      # that a bisect found the commit; otherwise CI itself pointed at it.
      def open_found(sha : String, searched : Bool) : Review
        build(sha, BISECT, "Vintage") do |branch|
          found = searched ? "Bisect found that #{branch} started failing with it" : "#{branch} started failing with it"
          "#{found}. Nobody asked for this revert: Vintage opened it. The change can come back as a new review once it is fixed."
        end
      end

      private def build(sha : String, author : Reviews::Author, by : String, & : String -> String) : Review
        raise Refused.new(Queue.off(@repository)) unless @repository.landing_enabled
        raise Refused.new("#{@repository.full_name} is archived on GitHub.") if @repository.archived
        remote = @host.remote(@organization, @repository)
        @mirror.fetch(remote)
        branch = @repository.default_branch
        tip = @mirror.branch(branch) || raise Refused.new("#{@repository.full_name} has no branch #{branch}.")
        commit = @mirror.log(tip, WINDOW).find { |candidate| candidate.sha == sha }
        raise Refused.new("#{sha[0, 7]} is not among the newest #{WINDOW} commits of #{branch}.") unless commit

        head = "#{PREFIX}#{sha[0, 12]}"
        if existing = Review.find_by(repository_id: @repository.id.not_nil!, source_ref: head, status: Review::OPEN)
          return existing
        end
        parent = @mirror.parent(sha) || raise Refused.new("#{sha[0, 7]} is the first commit of #{branch}; there is nothing to go back to.")
        merge = @mirror.merge(tip, parent, sha)
        tree = merge.tree
        unless tree
          raise Refused.new("Reverting #{sha[0, 7]} conflicts with later changes in #{merge.conflicts.first(5).join(", ")}. Revert it by hand on a branch and open a review.")
        end
        raise Refused.new("Nothing of #{sha[0, 7]} is left on #{branch} to revert.") if tree == @mirror.tree(tip)

        title = %(Revert "#{commit.subject}")[0, Reviews::Submit::TITLE_MAX]
        reverted = @mirror.commit_tree(tree, [tip], "#{title}\n\nThis reverts commit #{sha}.\n", author.name,
          "#{author.name}@users.noreply.github.com")
        @mirror.publish(remote, reverted, head)
        review = Reviews::Submit.new.open(@repository, author, title, head,
          intent: "Takes #{sha[0, 7]} back out of #{branch}.",
          why: yield(branch), revert: {sha, reverted}).review
        Feed.add(@repository, "revert", "#{review.label} reverts #{sha[0, 7]}, opened by #{by}.", review)
        Queue.request(@organization, Review.find!(review.id.not_nil!), @repository, by)
        review
      rescue ex : Reviews::Refused
        raise Refused.new(ex.message)
      end

      # The reason the revert gives: the branch's own failure when CI points at this commit, else who asked.
      private def why(sha : String, branch : String, user : User) : String
        health = Health.of(Board.commits(@repository))
        if health.failing? && health.suspects.any? { |suspect| suspect.sha == sha }
          "#{branch} started failing with it. The change can come back as a new review once it is fixed."
        else
          "#{user.handle} asked to take it back out of #{branch}. The change can come back as a new review."
        end
      end
    end
  end
end
