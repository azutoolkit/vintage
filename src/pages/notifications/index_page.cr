module Vintage
  struct Notifications::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    WORDS = {
      Notify::APPROVAL_NEEDED => {"Needs your approval", ""},
      Notify::COMMENT         => {"Comment", "quiet"},
      Notify::DID_NOT_LAND    => {"Did not land", "hi"},
      Notify::AGENT_STUCK     => {"Agent gave up", "hi"},
      Notify::APPROVED        => {"Approved", "ok"},
      Notify::LANDED          => {"Landed", "ok"},
      Notify::RED             => {"Branch is red", "hi"},
      Notify::UNPROVED        => {"Not proved", "hi"},
      Notify::TRUST_LOST      => {"Trust lost", "hi"},
      Notify::AGENT_REVIEWED  => {"Agent reviewed", ""},
      Notify::CONFLICTS       => {"Conflict", "hi"},
    }

    def initialize(@shell : Shell::Data, @organization : Organization, @rows : Array(Notification), @github : Bool,
                   @messages : Hash(String, String) = {} of String => String,
                   @visibility : Repositories::Visibility = Repositories::Visibility.everything)
    end

    def render_html : String
      reviews = Review.where(id: @rows.compact_map(&.review_id).uniq).all.to_h { |review| {review.id.not_nil!, review} }
      repositories = Repository.where(id: @rows.compact_map(&.repository_id).uniq).all.to_h { |repository| {repository.id.not_nil!, repository} }
      view data: Shell.with(@shell, {
        "events"   => "/#{@organization.slug}/for-you/events",
        "read"     => "/#{@organization.slug}/for-you/read",
        "github"   => @github,
        "messages" => @messages,
        "unread"   => @rows.count(&.unread?),
        "kept"     => Notify::KEPT.total_days.to_i,
        "shown"    => Notify::SHOWN,
        "rows"     => @rows.map { |row| row(row, reviews, repositories) },
      })
    end

    private def row(row : Notification, reviews : Hash(Int64, Review), repositories : Hash(Int64, Repository))
      label, tone = WORDS[row.kind]? || {row.kind, "quiet"}
      review = row.review_id.try { |id| reviews[id]? }
      repository = row.repository_id.try { |id| repositories[id]? }
      sight = review ? @visibility.on(review) : @visibility
      {
        "label"      => label,
        "tone"       => tone,
        "line"       => sight.scrub(repository, row.line),
        "unread"     => row.unread?,
        "when"       => Glance.ago(row.created_at),
        "repository" => repository.try(&.name) || "",
        "href"       => href(review, repository),
      }
    end

    private def href(review : Review?, repository : Repository?) : String
      return "/#{@organization.slug}/reviews/#{review.number}" if review
      return "/#{@organization.slug}/landing/#{repository.name}" if repository
      "/#{@organization.slug}/inbox"
    end
  end
end
