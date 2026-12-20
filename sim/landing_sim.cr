# The landing queue under a deterministic simulation (Azu Sim, docs/how-to/develop/simulate-landing.md).
#
#   crystal build sim/landing_sim.cr -Dazu_sim -o bin/landing_sim
#   bin/landing_sim --seeds 20 --chaos     # universes until one breaks a rule below
#   bin/landing_sim --replay 0x2a          # the timeline of one of them, the same every time
#
# Authors open changes, reviewers approve them, people ask to land them and push new revisions meanwhile; CI
# answers late, twice or red; someone pushes to main by hand; the worker sweeps. All of it runs against the
# test database (`vintage_test_db`, emptied before every universe) and real Git, one seed deciding who goes when.
ENV["CRYSTAL_ENV"] = "test"
ENV["LANDING_CHECK_TIMEOUT_MINUTES"] = "1"
SCRATCH = File.join(Dir.tempdir, "vintage-sim-#{Process.pid}")
ENV["VINTAGE_MIRRORS"] = File.join(SCRATCH, "mirrors")

# Connections are kept between universes: with crystal-db's default of one idle connection, almost every
# statement would open a new one (a SCRAM handshake each), and a universe would take a minute.
require "azu/env"
Azu::Env.load_all
url = URI.parse(ENV["DATABASE_URL"])
url.query = [url.query, "max_idle_pool_size=50"].compact.join('&') unless url.query.try(&.includes?("max_idle_pool_size"))
ENV["DATABASE_URL"] = url.to_s

# Before the app: the simulated database selects CQL's crystal-db driver.
require "azu/sim/postgres"
require "../src/vintage"
require "../spec/support/database"
require "../spec/support/fake_github"
require "../spec/support/fixtures"
require "./support/*"

Azu::Sim::Postgres.url = ENV["DATABASE_URL"]
LandingSim.hold_database_still
# The cache starts its cleanup fiber on first use: before any universe, so it is not one universe's task.
Azu.cache
at_exit { FileUtils.rm_rf(SCRATCH) }

Azu::Sim.on_universe_start { |_| LandingSim.reset }
Azu::Sim.setup { |_| LandingSim.seed }

Azu::Sim.scenario "landing" do |sim|
  spawn(name: "ci") { LandingSim::Actors.ci(sim) }
  spawn(name: "worker") { LandingSim::Actors.worker(sim) }
  spawn(name: "outsider") { LandingSim::Actors.outsider(sim) }
  sim.concurrently(LandingSim::CHANGES) { |index| LandingSim::Actors.change(sim, index) }
end

Azu::Sim.invariant("Landing#one_batch_under_test") { LandingSim::Rules.one_batch_under_test }
Azu::Sim.invariant("Landing#landed_reviews_have_landed") { LandingSim::Rules.landed_reviews_have_landed }
Azu::Sim.invariant("Landing#lands_the_approved_latest_revision") { LandingSim::Rules.lands_the_approved_latest_revision }
Azu::Sim.invariant("Landing#main_only_moves_to_tested_commits") { LandingSim::Rules.main_only_moves_to_tested_commits }
Azu::Sim.eventually("every landing request ends", within: 2.hours) { LandingSim::Rules.nothing_live? }

Azu::Sim.main
