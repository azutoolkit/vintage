module Vintage
  module PullRequests
    # Turns what happens to a pull request on GitHub into what happens to a review: opening one opens a review,
    # a new commit adds a revision, closing or merging ends it. A pull request Vintage opened itself is never
    # adopted, and neither is one from a fork (Vintage reads code from the repository's own mirror).
    class Adopt
      TITLE_MAX = Reviews::Submit::TITLE_MAX

      def initialize(@api : GitHub::Api = GitHub.api, @host : Hosts::Host = Hosts.current)
      end

      # One `pull_request` webhook. True when it changed something.
      def event(repository : Repository, action : String, pull : GitHub::PullRequest, sender : String) : Bool
        return false unless PullRequests.enabled?(repository)
        case action
        when "opened", "reopened", "ready_for_review" then opened(repository, pull)
        when "synchronize"                            then pushed(repository, pull)
        when "edited"                                 then edited(repository, pull)
        when "closed"                                 then closed(repository, pull, sender)
        else                                               false
        end
      end

      # Reads the repository's open pull requests from GitHub and catches up on whatever no webhook told:
      # new ones, new commits, and pull requests that were closed or merged meanwhile.
      def catch_up(repository : Repository) : Int32
        return 0 unless PullRequests.enabled?(repository)
        organization = Organization.find?(repository.organization_id) || return 0
        token = @host.api_token(organization) || return 0
        open = @api.open_pulls(token, repository.full_name)
        changed = open.count { |pull| opened(repository, pull) || pushed(repository, pull) }
        numbers = open.map(&.number).to_set
        Review.where(repository_id: repository.id.not_nil!, status: Review::OPEN, pull_state: "open").all.each do |review|
          number = review.pull_number
          next if number.nil? || numbers.includes?(number)
          pull = @api.pull(token, repository.full_name, number)
          changed += 1 if !pull.open? && closed(repository, pull, "someone on GitHub")
        end
        changed
      end

      private def opened(repository : Repository, pull : GitHub::PullRequest) : Bool
        return false unless pull.open? && !pull.draft
        return false if pull.author == PullRequests.bot
        return false unless pull.head_repository == repository.full_name
        # A branch Vintage pushed is the mirror of a review that exists, whoever GitHub says opened it.
        return false if pull.head_ref.starts_with?("vintage/")
        id = repository.id.not_nil!
        if review = Review.find_by(repository_id: id, pull_number: pull.number)
          return false unless review.closed?
          Review.where(id: review.id.not_nil!).update_all(pull_state: "open")
          review.pull_state = "open"
          Reviews::Close.reopen(review)
          return true
        end
        # A review already follows this branch: the pull request is its mirror, opened by hand.
        if review = Review.find_by(repository_id: id, source_ref: pull.head_ref, base_ref: pull.base_ref, status: Review::OPEN, pull_number: nil)
          Review.where(id: review.id.not_nil!).update_all(pull_number: pull.number, pull_state: "open")
          Background.mirror_pull(review.id.not_nil!)
          return true
        end
        Reviews::Submit.new.open(repository, author(pull.author), pull.title.strip[0, TITLE_MAX], pull.head_ref, pull.base_ref,
          intent: Body.without_block(pull.body), pull_number: pull.number)
        true
      rescue ex : Reviews::Refused
        Log.info { "pull request #{repository.full_name}##{pull.number} was not adopted: #{ex.message}" }
        false
      end

      # A new commit on the pull request's branch is a new revision, unless the push itself already made one.
      private def pushed(repository : Repository, pull : GitHub::PullRequest) : Bool
        review = Review.find_by(repository_id: repository.id.not_nil!, pull_number: pull.number) || return false
        return false unless review.open? && pull.head_sha.matches?(Git::SHA)
        id = review.id.not_nil!
        return false if Revision.where(review_id: id, requested_ref: pull.head_sha).exists?
        return false if Revision.where(review_id: id, head_sha: pull.head_sha).exists?
        return false if Revision.where(review_id: id, state: Revision::PENDING).exists?
        Reviews::Submit.new.revise(review, author(pull.author), pull.head_sha)
        true
      rescue Reviews::Refused
        false
      end

      private def edited(repository : Repository, pull : GitHub::PullRequest) : Bool
        review = Review.find_by(repository_id: repository.id.not_nil!, pull_number: pull.number) || return false
        title = pull.title.strip[0, TITLE_MAX]
        return false unless review.origin == Review::GITHUB && review.open? && !title.empty? && title != review.title
        Review.where(id: review.id.not_nil!).update_all(title: title, updated_at: Time.utc)
        review.title = title
        Intent.stale(review)
        Live.review(review, "review")
        true
      end

      private def closed(repository : Repository, pull : GitHub::PullRequest, sender : String) : Bool
        review = Review.find_by(repository_id: repository.id.not_nil!, pull_number: pull.number) || return false
        return false unless review.open?
        Review.where(id: review.id.not_nil!).update_all(pull_state: "closed")
        review.pull_state = "closed"
        pull.merged ? Reviews::Close.merged_elsewhere(review, sender) : Reviews::Close.run(review, sender)
        true
      end

      # The person behind a GitHub login, when they have signed in to Vintage before.
      private def author(login : String) : Reviews::Author
        User.find_by(login: login).try { |user| Reviews::Author.user(user) } || Reviews::Author.new(Review::USER, login)
      end
    end
  end
end
