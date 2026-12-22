---
description: Run the landing simulation, read a failing seed, and replay it until the bug is fixed.
---

# Simulate landing

`sim/landing_sim.cr` runs the landing queue under [Azu Sim](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/sim.md):
one seed decides the order in which people, CI and the worker act, and what time it is. Each seed is a
universe that starts from an empty database and a fresh repository, and it can be replayed exactly.

A universe has three authors and a reviewer opening, approving, revising and taking back five changes. CI
answers every commit that is pushed for testing: mostly green, sometimes late (past the landing timeout),
sometimes twice. The worker sweeps every minute, and someone pushes to `main` by hand now and then.

After every step the simulation checks the rules of `AGENTS.md`:

| Rule | It fails when |
| :--- | :--- |
| `Landing#one_batch_under_test` | Two batches of the repository are under test at once |
| `Landing#landed_reviews_have_landed` | A review says landed without a landed entry and commit |
| `Landing#lands_the_approved_latest_revision` | What landed is not the review's latest revision, or nobody but its author approved it |
| `Landing#main_only_moves_to_tested_commits` | `main` has a commit that no batch tested, or whose checks did not pass |
| every landing request ends | Something is still queued or under test two virtual hours after the last person acted |

## Run it

It needs the test database, as the specs do, and `-Dazu_sim`:

```bash
crystal build sim/landing_sim.cr -Dazu_sim -o bin/landing_sim
```

```bash
bin/landing_sim --seeds 20
```

`--chaos` adds faults: deadlocks and lost connections on statements, crashed jobs, duplicated deliveries
and a wall clock that jumps. A step that a fault broke is what the fault is for; whatever Vintage does
next must still keep the rules.

```bash
bin/landing_sim --seeds 20 --chaos
```

It turns autovacuum off for the tables of that database: vacuum and analyze run on real time, and in a long
run they would change the order in which a query returns its rows halfway through a universe, so a seed would
not replay. The specs do not mind.

A universe takes a few seconds: every merge, commit and push is a real `git`, and every statement a round
trip to PostgreSQL. Neither moves virtual time.

## Read a failure

The run stops at the first seed that breaks a rule. It prints the steps of that universe (statements,
notes such as `outsider pushed 2fb36c5 to main`, faults) and then the rule, what it found and how to replay:

```
INVARIANT_VIOLATION  Landing#main_only_moves_to_tested_commits
  main has 57cf57e, which no landing batch tested
  scenario landing, seed 0x9a693982ad9bc5a7, at 43030 ms of virtual time, 653 events
  replay:  bin/landing_sim --replay 0x9a693982ad9bc5a7
```

A failing seed is a bug in Vintage, in the simulation's model of the world, or in the simulator.

- **In Vintage:** write a spec in `spec/services/landing/` that puts the same state in place and fails, then fix it.
  The fix and its spec go in one commit. Do not loosen a rule to make a seed pass.
- **In the model:** the scenario asked something no real person or machine would. Fix the actor or the
  rule in `sim/support/`, and say why in a comment.

Replay the seed after the fix. `--replay` runs the universe twice and says `NONDETERMINISM` when the two
runs differ, so a green replay is the same universe as the failing one.

## In CI

CI builds the simulation and runs 20 seeds with faults in a job of its own, beside the specs. It also runs it with a bug planted
on purpose (`LANDING_SIM_PLANTED=1`: the orchestrator takes every commit for passed) and expects a failure,
so a simulation that stopped finding anything does not pass unnoticed.
