module LandingSim
  # The people and machines around the landing queue. Each is a task; the seed decides when it acts.
  module Actors
    alias Landing = Vintage::Landing

    # One verdict per commit: CI answers the same for the same commit, however often it is asked.
    @@verdicts = {} of String => String
    @@answered = 0

    def self.reset : Nil
      @@verdicts.clear
      @@answered = 0
    end

    # One step of an actor. Vintage refusing is an answer, noted in the timeline. A step that an injected
    # fault broke (a deadlock victim, a lost connection) is what the fault is for. Anything else is a bug.
    # Whether the step went through.
    def self.attempt(sim : Azu::Sim::Context, what : String, &) : Bool
      yield
      true
    rescue ex : Azu::Sim::Halt
      raise ex
    rescue ex : Vintage::Reviews::Refused
      sim.note "#{what}: refused: #{ex.message}"
      false
    rescue ex
      raise ex unless Azu::Sim.world.current_task.faulted?
      sim.note "#{what}: #{ex.class} after a fault"
      false
    end

    # An author's change: opened, approved, asked to land (before or after the approval), sometimes revised
    # while it waits or is under test, sometimes taken back.
    def self.change(sim : Azu::Sim::Context, index : Int32) : Nil
      author = LandingSim.people[AUTHORS[index % AUTHORS.size]]
      login = author.login.not_nil!
      branch = "change-#{index}"
      title = "Change #{index}"
      sleep sim.rand(0..30).seconds
      LandingSim.workshop.commit(branch, title, edit(sim, index, "a"), from: "main", author: login)
      id = nil
      attempt(sim, "open #{branch}") do
        id = Vintage::Reviews::Submit.new.open(LandingSim.repository, Fixtures.author(author), title, branch).review.id
      end
      id = id || return

      early = sim.chance(0.5)
      request(sim, id, login) if early
      approve(sim, id)
      request(sim, id, login) unless early

      if sim.chance(0.4)
        sleep sim.rand(1..90).seconds
        LandingSim.workshop.commit(branch, "#{title}, again", edit(sim, index, "b"), author: login)
        attempt(sim, "revise #{branch}") { Vintage::Reviews::Submit.new.revise(LandingSim.review(id), Fixtures.author(author)) }
        approve(sim, id) if sim.chance(0.8)
      end

      if sim.chance(0.1)
        sleep sim.rand(1..90).seconds
        attempt(sim, "cancel #{branch}") { Landing::Queue.cancel(LandingSim.review(id), LandingSim.repository, login) }
      end
    end

    # A line of the shared file (changes can overlap or conflict) or a file of the change's own.
    private def self.edit(sim : Azu::Sim::Context, index : Int32, version : String) : Hash(String, String?)
      if sim.chance(0.5)
        line = sim.rand(1..12)
        {"src/app.rb" => LandingSim.app(line, "line #{line}, change #{index}#{version}")} of String => String?
      else
        {"src/change_#{index}.rb" => "change #{index}, version #{version}\n"} of String => String?
      end
    end

    # What the approve button does: the reviewer read some revision, and approves it only if it is still the
    # latest (`Approvals::CreateEndpoint`).
    def self.approve(sim : Azu::Sim::Context, id : Int64) : Nil
      reviewer = LandingSim.people[REVIEWER]
      seen = nil
      return unless attempt(sim, "open the review page") { seen = target(id).try(&.number) }
      sleep sim.rand(1..40).seconds
      attempt(sim, "approve") do
        review = LandingSim.review(id)
        latest = target(id)
        refusal = Vintage::Reviews::Approve.refusal(review, LandingSim.repository, latest, reviewer, true,
          Vintage::Repositories::Visibility.everything)
        refusal ||= "#{latest.label} arrived since the page was opened" if latest && latest.number != seen
        if latest && refusal.nil?
          Vintage::Reviews::Approve.give(review, latest, reviewer)
        else
          sim.note "approve #{review.label}: #{refusal}"
        end
      end
    end

    def self.request(sim : Azu::Sim::Context, id : Int64, login : String) : Nil
      sleep sim.rand(0..20).seconds
      attempt(sim, "request") do
        sim.note Landing::Queue.request(LandingSim.organization, LandingSim.review(id), LandingSim.repository, login)
      end
    end

    private def self.target(id : Int64) : Revision?
      Vintage::Reviews::Standing.target(Revision.where(review_id: id).order(number: :asc).all)
    end

    # CI: answers each commit pushed for testing, mostly green, sometimes late (past the landing timeout),
    # sometimes twice.
    def self.ci(sim : Azu::Sim::Context) : Nil
      loop do
        sleep sim.rand(2..10).seconds
        fresh = LandingSim.host.tested[@@answered..]
        @@answered = LandingSim.host.tested.size
        fresh.each do |sha|
          verdict = @@verdicts[sha] ||= sim.chance(0.8) ? Check::PASSED : Check::FAILED
          (sim.chance(0.15) ? 2 : 1).times do
            late = sim.chance(0.1) ? sim.rand(61..120) : sim.rand(3..45)
            spawn(name: "ci report") { report(sim, sha, verdict, late.seconds) }
          end
        end
      end
    end

    private def self.report(sim : Azu::Sim::Context, sha : String, verdict : String, after : Time::Span) : Nil
      sleep after
      attempt(sim, "ci #{sha[0, 7]}") do
        Landing::Checks.record(LandingSim.repository, sha, "ci", verdict, verdict == Check::FAILED ? "a test failed" : nil)
        Vintage::Background.land(LandingSim.repository.id.not_nil!)
      end
    end

    # The worker's sweep, which picks up a queue nobody triggered.
    def self.worker(sim : Azu::Sim::Context) : Nil
      loop do
        sleep 1.minute
        attempt(sim, "sweep") { Landing::Orchestrator.sweep }
      end
    end

    # Someone with push access edits the README on main by hand, twice at most.
    def self.outsider(sim : Azu::Sim::Context) : Nil
      2.times do |time|
        sleep sim.rand(30..600).seconds
        next unless sim.chance(0.5)
        sha = LandingSim.workshop.commit("main", "Edit the README by hand", {"README.md" => "# App\n\nEdited by hand, #{time}.\n"} of String => String?, author: "outsider")
        LandingSim.outside << sha
        sim.note "outsider pushed #{sha[0, 7]} to main"
      end
    end
  end
end
