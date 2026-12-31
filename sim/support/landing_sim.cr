# The universe of `sim/landing_sim.cr`: one organization, one repository with landing on, and the people in it.
module LandingSim
  CHANGES  = 5
  APP      = (1..12).map { |n| "line #{n}" }
  AUTHORS  = %w(ana cara dan)
  REVIEWER = "ben"

  # The local host, without its stand-in CI: the commits it was asked to test wait for `Actors.ci`.
  class Host < Vintage::Hosts::Local
    getter tested = [] of String

    def speculated(repository : Repository, mirror : Vintage::Git::Mirror, sha : String) : Nil
      tested << sha
    end
  end

  class_property! host : Host
  class_property! organization : Organization
  class_property! repository : Repository
  class_property! workshop : Vintage::Hosts::Workshop
  class_getter people = {} of String => User
  # Main before the universe started, and what was pushed to it by hand since.
  class_property start = ""
  class_getter outside = [] of String

  # Autovacuum and autoanalyze run on real time: in a long run they rewrite tables and planner statistics in
  # the middle of a universe, and a query without ORDER BY then returns its rows in another order than the
  # replay of the same seed does. The simulation's tables hold still instead.
  HOLD_STILL = <<-SQL
    DO $$
    DECLARE name text;
    BEGIN
      FOR name IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
        EXECUTE format('ALTER TABLE %I SET (autovacuum_enabled = false, toast.autovacuum_enabled = false)', name);
      END LOOP;
    END $$
    SQL

  def self.hold_database_still : Nil
    VintageDB.exec_query { |connection| connection.exec(HOLD_STILL) }
  end

  def self.reset : Nil
    Database.clean
    Azu.cache.clear
    FileUtils.rm_rf(SCRATCH)
    Fixtures.restart_ids
    @@host = Host.new(File.join(SCRATCH, "origin"), ci: false)
    Vintage::Hosts.current = host
    Vintage::GitHub::Credentials.reset
    Vintage::GitHub.api = FakeGitHub.new
    Vintage::Background.inline = true
    Vintage::Agents::RateLimit.reset
    Vintage::AdvisoryLocks.reset
    # Nothing leaves the machine: Slack answers every post with 200.
    Vintage::Notify::Slack.transport = ->(_address : String, _body : String) { 200 }
    @@workshop = nil
    people.clear
    outside.clear
    Actors.reset
    Rules.reset
  end

  def self.seed : Nil
    (AUTHORS + [REVIEWER]).each { |login| people[login] = Fixtures.user(login) }
    @@organization = Fixtures.organization("acme", members: people.values, repositories: ["platform"])
    @@repository = Fixtures.repository(organization, "platform").tap do |repository|
      repository.landing_enabled = true
      repository.save!
    end
    @@workshop = Fixtures.seeded(repository)
    @@start = workshop.tip("main").not_nil!
  end

  def self.review(id : Int64) : Review
    Review.find!(id)
  end

  # The app with one line changed.
  def self.app(line : Int32, text : String) : String
    APP.map_with_index { |old, index| index + 1 == line ? text : old }.join("\n") + "\n"
  end
end

module Fixtures
  # Ids start over in every universe, so a seed sees the same ones however many universes ran before it.
  def self.restart_ids : Nil
    @@github_id = 5000_i64
  end
end
