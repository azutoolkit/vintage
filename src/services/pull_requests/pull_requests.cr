module Vintage
  # Reviews and GitHub pull requests, kept in step in both directions for the repositories that ask for it:
  # `Publish` writes a review to its pull request, `Adopt` turns a pull request opened on GitHub into a review.
  # Comments stay in Vintage.
  module PullRequests
    # The kinds of change (`Live.review`) that can alter what a pull request says.
    KINDS = {"revision", "approval", "landing", "review", "proof"}
    # The commit status Vintage reports on a review's head commit.
    CONTEXT = "vintage/review"

    def self.enabled?(repository : Repository) : Bool
      repository.pull_requests && repository.state == Repository::ACTIVE && !repository.archived
    end

    def self.url(repository : Repository, number : Int32) : String
      "#{GitHub::WEB_URL}/#{repository.full_name}/pull/#{number}"
    end

    def self.review_url(organization : Organization, review : Review) : String
      "#{GitHub::Manifest.app_url}/#{organization.slug}/reviews/#{review.number}"
    end

    # The login GitHub gives to what this instance's app does. A pull request opened by it is one of ours.
    def self.bot : String?
      GitHub::Credentials.current.try { |app| "#{app.slug}[bot]" }
    end

    # Something about `review` changed: its pull request is brought in step, in the background.
    def self.touch(review : Review, kind : String) : Nil
      return unless KINDS.includes?(kind)
      repository = Repository.find?(review.repository_id) || return
      Background.mirror_pull(review.id.not_nil!) if enabled?(repository)
    end
  end
end
