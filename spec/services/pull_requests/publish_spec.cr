require "../../spec_helper"

private record Yard, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

# acme/platform on a host with an installation token. `mirror: false` leaves the switch off.
private def yard(mirror : Bool = true, landing : Bool = false) : Yard
  Vintage::Hosts.current = TokenHost.new(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin")))
  Fixtures.app
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.pull_requests = mirror
  repository.landing_enabled = landing
  repository.save!
  workshop = Vintage::Hosts::Workshop.for(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin")), repository)
  workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => "line 1\nline 2\n"})
  Yard.new(organization, ana, ben, repository, workshop)
end

private def opened(yard : Yard, branch : String = "greeting", title : String = "Greet people") : Review
  yard.workshop.commit(branch, title, {"src/#{branch}.rb" => "puts :hello\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), title, branch,
    intent: "Say hello at boot.", why: "People asked.").review
end

private def fresh(review : Review) : Review
  Review.find!(review.id.not_nil!)
end

private def pull(yard : Yard, number : Int32 = 1) : Vintage::GitHub::PullRequest
  github.pulls["acme/platform"].find! { |pull| pull.number == number }
end

private def approve(yard : Yard, review : Review) : Nil
  Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, yard.ben)
end

# Holds this review's locks on a connection of its own, as another process would. The keys are the block's to release.
private def locked(*keys : Int64, &) : Nil
  DB.connect(ENV["DATABASE_URL"]) do |other|
    keys.each { |key| other.query_one("SELECT pg_try_advisory_lock($1)", key, as: Bool).should be_true }
    yield ->(key : Int64) { other.query_one("SELECT pg_advisory_unlock($1)", key, as: Bool).should be_true }
  end
end

private def writer(review : Review) : Int64
  Vintage::PullRequests::Publish::LOCK + review.id.not_nil!
end

private def waiter(review : Review) : Int64
  Vintage::PullRequests::Publish::WAITING + review.id.not_nil!
end

private def free!(review : Review) : Nil
  locked(writer(review), waiter(review)) { }
end

# Looks without taking the lock, which would get in the way of the write being watched.
private def held?(key : Int64) : Bool
  VintageDB.exec_query do |connection|
    connection.query_one("SELECT EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND granted AND " \
                         "((classid::bigint << 32) | objid::bigint) = $1 AND " \
                         "database = (SELECT oid FROM pg_database WHERE datname = current_database()))", key, as: Bool)
  end
end

# Runs a write in the background until it waits for its turn; gives what it ended with.
private def waiting(review : Review, limit : Time::Span = 20.seconds) : Channel(Exception?)
  done = Channel(Exception?).new(1)
  spawn do
    Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current, limit).run(review.id.not_nil!)
    done.send(nil)
  rescue ex
    done.send(ex)
  end
  100.times { held?(waiter(review)) ? break : sleep(20.milliseconds) }
  held?(waiter(review)).should be_true
  done
end

private def rename(review : Review, title : String) : Nil
  Review.where(id: review.id.not_nil!).update_all(title: title)
end

describe Vintage::PullRequests::Publish do
  it "opens a pull request for a new review, with its intent, a status block and a pending status" do
    yard = yard()
    review = opened(yard)

    saved = fresh(review)
    saved.pull_number.should eq 1
    saved.pull_state.should eq "open"
    saved.pull_error.should be_nil
    saved.origin.should eq Review::VINTAGE

    pull = pull(yard)
    pull.title.should eq "Greet people"
    pull.head_ref.should eq "greeting"
    pull.base_ref.should eq "main"
    pull.body.should start_with "Say hello at boot.\n\n**Why:** People asked."
    pull.body.should contain Vintage::PullRequests::Body::START
    pull.body.should contain "V-1 in Vintage"
    pull.body.should contain "/acme/reviews/1"

    sha, state, description, context = github.statuses.last
    sha.should eq yard.workshop.tip("greeting")
    state.should eq "pending"
    context.should eq "vintage/review"
    description.should_not be_empty
  end

  it "calls GitHub again only when what the pull request says has changed" do
    yard = yard()
    review = opened(yard)
    before = github.calls.size

    Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
    Vintage::Live.review(fresh(review), "review")

    github.calls.size.should eq before
  end

  it "says on the pull request whether the change proved itself" do
    yard = yard()
    expect = Vintage::Hosts::Local::EXPECT_FILE
    yard.workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
    yard.workshop.commit("fix", "Fix", {"src/greet.rb" => "puts \"hello\"\n", expect => "expect src/greet.rb contains hello\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Fix the greeting", "fix").review
    Vintage::Proofs.declare(review, Vintage::Proofs.declaration("fix", [expect]))
    Vintage::Proofs.start(review, Vintage::Landing::Queue.target(review).not_nil!)

    pull(yard).body.should contain "**Proof:** proved. The tests fail without the change and pass with it."
  end

  it "lists a missing proof among what the review needs, when the policy asks for one" do
    yard = yard()
    yard.organization.policy = "rules:\n  - name: prove-it\n    require: {proof: true}\n"
    yard.organization.save!
    expect = Vintage::Hosts::Local::EXPECT_FILE
    yard.workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"hello\"\n"})
    yard.workshop.commit("fix", "Test", {expect => "expect src/greet.rb contains hello\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Fix the greeting", "fix").review
    Vintage::Proofs.declare(review, Vintage::Proofs.declaration("fix", [expect]))
    Vintage::Proofs.start(review, Vintage::Landing::Queue.target(review).not_nil!)
    approve(yard, review)

    body = pull(yard).body
    body.should contain "- Needs a proof, because rule “prove-it” asks for one. The tests pass without the change"
    body.should_not contain "Approved in Vintage."
    body.should_not contain "**Proof:**"
    github.statuses.last[1].should eq "pending"
  end

  it "reports success and says approved once the review has its approvals" do
    yard = yard()
    review = opened(yard)

    approve(yard, review)

    github.statuses.last[1].should eq "success"
    github.statuses.last[2].should eq "Approved in Vintage"
    pull(yard).body.should contain "Approved in Vintage."
    pull(yard).state.should eq "open"
  end

  it "names the revision it judges, not a later one that could not be read" do
    yard = yard()
    review = opened(yard)
    # A branch that was never pushed cannot be read: v2 is not a revision anyone can review.
    Vintage::Reviews::Submit.new.revise(fresh(review), Fixtures.author(yard.ana), "not-pushed")
    Revision.where(review_id: review.id.not_nil!).order(number: :asc).all.map(&.state).should eq [Revision::READY, Revision::FAILED]

    pull(yard).body.should contain "· v1 ·"
    pull(yard).body.should_not contain "· v2"
  end

  it "keeps what the author wrote on GitHub around its own block when the review started there" do
    yard = yard()
    tip = yard.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    github.open_pull("acme/platform", "Fix the thing", "fix", tip, body: "My own words.\n\n- [ ] a checklist")
    Vintage::PullRequests::Adopt.new(github, Vintage::Hosts.current).catch_up(yard.repository)

    body = pull(yard).body
    body.should start_with "My own words.\n\n- [ ] a checklist"
    body.scan(Vintage::PullRequests::Body::START).size.should eq 1

    approve(yard, Review.find_by!(pull_number: 1))
    again = pull(yard).body
    again.should start_with "My own words.\n\n- [ ] a checklist"
    again.scan(Vintage::PullRequests::Body::START).size.should eq 1
    again.should contain "Approved in Vintage."
    pull(yard).title.should eq "Fix the thing"
  end

  it "closes the pull request with the landed commit when the review lands" do
    yard = yard(landing: true)
    review = opened(yard)
    approve(yard, review)

    Vintage::Landing::Queue.request(yard.organization, fresh(review), yard.repository, "ben")
    Vintage::Background.land(yard.repository.id.not_nil!)

    fresh(review).status.should eq Review::LANDED
    landed = yard.workshop.tip("main").not_nil!
    pull(yard).state.should eq "closed"
    fresh(review).pull_state.should eq "closed"
    github.comments.size.should eq 1
    github.comments.last[2].should contain "Landed on `main` as `#{landed[0, 7]}`"
    pull(yard).body.should contain "Landed on `main` as `#{landed[0, 7]}`"
    github.statuses.last[1].should eq "success"
  end

  # Seen on the first live run: after a landing failed, the pull request still said only "Approved in Vintage".
  it "says that a landing was tried and why it stopped, until a new revision arrives" do
    yard = yard(landing: true)
    review = opened(yard)
    approve(yard, review)
    revision = Vintage::Landing::Queue.target(fresh(review)).not_nil!
    entry = LandingEntry.new(yard.organization.id.not_nil!, yard.repository.id.not_nil!, review.id.not_nil!, revision.id.not_nil!, "ben")
    Vintage::Landing::Queue.finish(entry, LandingEntry::FAILED, "The check ci failed on 4074ad5.")
    Vintage::Live.review(fresh(review), "landing")

    pull(yard).body.should contain "A landing was tried and did not go through. The check ci failed on 4074ad5."
    pull(yard).state.should eq "open"

    yard.workshop.commit("greeting", "Fix", {"src/greeting.rb" => "puts :hi\n"})
    Vintage::Reviews::Submit.new.revise(fresh(review), Fixtures.author(yard.ana))
    pull(yard).body.should_not contain "A landing was tried"
  end

  it "closes the pull request when the review is closed, and opens it again with the review" do
    yard = yard()
    review = opened(yard)

    Vintage::Reviews::Close.run(fresh(review), "ana")
    pull(yard).state.should eq "closed"
    github.comments.last[2].should eq "The review was closed by `ana`."

    Vintage::Reviews::Close.reopen(fresh(review))
    pull(yard).state.should eq "open"
    fresh(review).pull_state.should eq "open"
    github.comments.size.should eq 1
  end

  it "pushes a branch of its own for a review of a bare commit, and removes it when the review ends" do
    yard = yard()
    tip = yard.workshop.commit("scratch", "Loose", {"src/loose.rb" => "1\n"}, from: "main")
    yard.workshop.delete_branch("scratch")
    yard.workshop.commit("keep", "Keep the commit reachable", {"src/loose.rb" => "1\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "A bare commit", yard.workshop.tip("keep").not_nil!).review

    saved = fresh(review)
    saved.pull_branch.should eq "vintage/review/1"
    pull(yard).head_ref.should eq "vintage/review/1"
    yard.workshop.tip("vintage/review/1").should eq yard.workshop.tip("keep")

    Vintage::Reviews::Close.run(saved, "ana")
    yard.workshop.tip("vintage/review/1").should be_nil
  end

  it "adopts the open pull request of the same branch instead of failing" do
    yard = yard()
    tip = yard.workshop.commit("greeting", "Greet", {"src/greeting.rb" => "puts :hello\n"}, from: "main")
    yard.repository.pull_requests = false
    yard.repository.save!
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Greet people", "greeting").review
    github.open_pull("acme/platform", "By hand", "greeting", tip, body: "Opened by hand.")
    yard.repository.pull_requests = true
    yard.repository.save!

    Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)

    fresh(review).pull_number.should eq 1
    github.pulls["acme/platform"].size.should eq 1
    pull(yard).body.should start_with "Opened by hand."
    pull(yard).body.should contain "V-1 in Vintage"
  end

  it "stores what GitHub refused, shows nothing else, and clears it when a later try succeeds" do
    yard = yard()
    github.failure = Vintage::GitHub::Error.new(403, "GitHub answered 403: Resource not accessible by integration")
    review = opened(yard)

    fresh(review).pull_number.should be_nil
    fresh(review).pull_error.should eq "GitHub answered 403: Resource not accessible by integration"

    github.failure = nil
    Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
    fresh(review).pull_number.should eq 1
    fresh(review).pull_error.should be_nil
  end

  it "does not notify the people a policy sentence names" do
    Vintage::PullRequests::Body.quiet("One approval from @acme/payments or @dkim.").should eq "One approval from `@acme/payments` or `@dkim`."
    Vintage::PullRequests::Body.quiet("Mail ana@example.test, see `@dkim`.").should eq "Mail ana@example.test, see `@dkim`."
  end

  it "writes nothing for a repository whose switch is off, or on a host without GitHub" do
    yard = yard(mirror: false)
    review = opened(yard)
    fresh(review).pull_number.should be_nil
    github.calls.should be_empty

    yard.repository.pull_requests = true
    yard.repository.save!
    Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
    Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
    fresh(review).pull_number.should be_nil
    github.calls.should be_empty
  end

  # Seen on 2026-12-23: updates that came together failed on each other and three of them were on their last retry.
  describe "when updates of one review come together" do
    it "waits for the write under way, and writes what the review says by then" do
      review = opened(yard())
      locked(writer(review)) do |release|
        done = waiting(review)
        rename(review, "Greet everyone")
        release.call(writer(review))
        done.receive.should be_nil
      end

      github.pulls["acme/platform"].first.title.should eq "Greet everyone"
      free!(review)
    end

    it "leaves the write to the update that already waits" do
      review = opened(yard())
      rename(review, "Greet everyone")
      calls = github.calls.size
      locked(writer(review), waiter(review)) do
        Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
      end

      github.calls.size.should eq calls
      free!(review)
    end

    it "gives up its place before it reads the review, so that a later change is not left to it" do
      review = opened(yard())
      rename(review, "Greet everyone")
      seen = nil
      github.on_update = -> { seen = {held?(writer(review)), held?(waiter(review))} }
      Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
      seen.should eq({true, false})

      rename(review, "Greet all")
      seen = nil
      locked(writer(review)) do |release|
        done = waiting(review)
        release.call(writer(review))
        done.receive.should be_nil
      end
      seen.should eq({true, false})
    end

    it "is tried again later when the write under way does not end" do
      review = opened(yard())
      locked(writer(review)) do
        waiting(review, 600.milliseconds).receive.should be_a Vintage::PullRequests::Publish::Busy
      end
      free!(review)
    end

    it "keeps no lock when GitHub refuses" do
      review = opened(yard())
      rename(review, "Greet everyone")
      github.failure = Vintage::GitHub::Error.new(502, "GitHub answered 502")
      expect_raises(Vintage::GitHub::Error) do
        Vintage::PullRequests::Publish.new(github, Vintage::Hosts.current).run(review.id.not_nil!)
      end
      free!(review)
    end
  end
end
