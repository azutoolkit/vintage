module Vintage
  struct Landing::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repository : Repository,
                   @commits : Array(Landing::Board::Commit), @testing : Landing::Board::Testing?,
                   @queued : Array(Landing::Board::Waiting), @stopped : Array(Landing::Board::Stopped),
                   @feed : Array(LandingEvent), @admin : Bool, @can_write : Bool = false,
                   @messages : Hash(String, String) = {} of String => String, @bisection : Bisection? = nil,
                   @visibility : Repositories::Visibility = Repositories::Visibility.everything)
    end

    def render_html : String
      branch = @repository.default_branch
      dot, health = Landing::Words.health(@commits.first?.try(&.verdict) || Landing::Checks::Verdict::None, branch)
      view data: Shell.with(@shell, {
        "events"     => "/#{@organization.slug}/events/landing",
        "back"       => "/#{@organization.slug}/landing",
        "hold"       => Landing::Hold.on? ? Landing::Hold::SENTENCE : "",
        "settings"   => @admin ? "/#{@organization.slug}/settings/repositories" : "",
        "repository" => {
          "name" => @repository.name, "full_name" => @repository.full_name, "branch" => branch,
          "on" => @repository.landing_enabled && !@repository.archived, "waits" => @repository.waits_for_checks?,
          "required" => @repository.required_check_names.join(", "),
        },
        "health"   => {"dot" => dot, "text" => health},
        "red"      => red_data,
        "messages" => @messages,
        "commits"  => @commits.map { |commit| commit_data(commit) },
        "testing"  => testing_data,
        "pipeline" => pipeline_data,
        "queued"   => @queued.map { |waiting| waiting_data(waiting) },
        "stopped"  => stopped(@stopped.reject(&.already_there?)),
        "already"  => stopped(@stopped.select(&.already_there?)),
        "feed"     => @feed.map { |event| {"line" => @visibility.scrub(@repository, event.line), "at" => event.created_at, "kind" => event.kind} },
      })
    end

    private def stopped(items : Array(Landing::Board::Stopped))
      Landing::Words.stopped(@organization, items, {@repository.id.not_nil! => @repository.name}, @visibility)
    end

    # The default branch is failing: where it started, and the commits a person can take back out.
    private def red_data
      health = Landing::Health.of(@commits)
      return {"shown" => false} unless health.failing? && @repository.landing_enabled
      {
        "shown"    => true,
        "sentence" => health.sentence(@repository.default_branch),
        "action"   => "/#{@organization.slug}/landing/#{@repository.name}/reverts",
        "can"      => @can_write,
        "suspects" => health.suspects.map { |commit| commit_data(commit).merge({"full" => commit.sha}) },
        "bisect"   => bisect_data,
      }
    end

    # What the search for the failing commit is doing, or how it ended. Shown while the failing commit it is about is among the newest.
    private def bisect_data
      hidden = {"shown" => false, "state" => "", "line" => "", "chip" => "", "revert" => nil}
      bisection = @bisection || return hidden
      return hidden unless @commits.any? { |commit| commit.sha == bisection.bad_sha } && bisection.candidates > 1
      revert = bisection.revert_review_id.try { |id| Review.find?(id) }
      {
        "shown"  => true,
        "state"  => bisection.state,
        "line"   => Landing::Words.bisect(bisection, @repository.default_branch),
        "chip"   => {Bisection::RUNNING => "Searching", Bisection::FOUND => "Found"}.fetch(bisection.state, "Stopped"),
        "revert" => revert ? {"label" => revert.label, "href" => "/#{@organization.slug}/reviews/#{revert.number}"} : nil,
      }
    end

    private def commit_data(commit : Landing::Board::Commit)
      dot, verdict = Landing::Words.verdict(commit.verdict)
      review = commit.review
      {
        "sha"     => commit.sha[0, 7],
        "subject" => commit.subject,
        "author"  => commit.author,
        "at"      => commit.at,
        "dot"     => dot,
        "verdict" => verdict,
        "review"  => review ? {"label" => review.label, "href" => "/#{@organization.slug}/reviews/#{review.number}"} : nil,
      }
    end

    # The three places a change can be, in one line each: in line, under test, on the branch.
    private def pipeline_data
      checks = @testing.try(&.checks)
      {
        "waiting" => @queued.size,
        "testing" => @testing.try(&.members.map(&.review.label).join(", ")) || "",
        "passed"  => checks.try(&.count { |check| check.state == "passed" }) || 0,
        "checks"  => checks.try(&.size) || 0,
        "tip"     => @commits.first?.try(&.sha[0, 7]) || "",
      }
    end

    private def testing_data
      testing = @testing
      return {"shown" => false} unless testing
      {
        "shown"   => true,
        "sha"     => testing.batch.tip_sha[0, 7],
        "ref"     => testing.batch.ref,
        "since"   => testing.batch.created_at,
        "members" => testing.members.map { |waiting| waiting_data(waiting) },
        "checks"  => testing.checks.map { |check| {"name" => check.name, "state" => check.state, "summary" => check.summary || ""} },
        "waits"   => @repository.waits_for_checks?,
      }
    end

    private def waiting_data(waiting : Landing::Board::Waiting)
      review = waiting.review
      {
        "place"  => waiting.place,
        "label"  => review.label,
        "title"  => review.title,
        "href"   => "/#{@organization.slug}/reviews/#{review.number}",
        "author" => review.author_name,
        "agent"  => review.by_agent?,
        "by"     => waiting.entry.requested_by,
        "at"     => waiting.entry.created_at,
        "solo"   => waiting.entry.solo,
      }
    end
  end
end
