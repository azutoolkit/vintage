module Vintage
  module Landing
    # Why a change did not land: the sentence the orchestrator stores on the landing, and the reason it counts
    # as on the Insights page. The wording and `kind` live together so that one cannot change without the other.
    module Failure
      CONFLICT  = "conflict"
      CHECKS    = "checks"
      NO_CHECKS = "no-checks"
      SLOW      = "slow"
      PUSH      = "push"
      REFUSED   = "refused"
      ALREADY   = "already"
      OTHER     = "other"

      ALL = [CONFLICT, CHECKS, NO_CHECKS, SLOW, PUSH, REFUSED, ALREADY, OTHER]

      def self.conflict(branch : String, paths : Array(String)) : String
        "It no longer merges into #{branch}: #{shown(paths)} #{paths.size == 1 ? "conflicts" : "conflict"}."
      end

      # `said` holds "name: summary" for the checks that explained themselves.
      def self.checks_failed(names : Array(String), said : Array(String), sha : String) : String
        reason = "#{names.size == 1 ? "The check #{names.first}" : "The checks #{names.join(", ")}"} failed on #{short(sha)}."
        said.empty? ? reason : "#{reason} #{said.join("; ")}."
      end

      def self.no_checks(sha : String, minutes : Int32) : String
        "No check reported on #{short(sha)} within #{minutes} minutes. CI has to run on branches named vintage/landing/*."
      end

      def self.slow(sha : String, minutes : Int32) : String
        "The checks on #{short(sha)} did not finish within #{minutes} minutes."
      end

      # `said` is the host's own reason.
      def self.push(branch : String, said : String) : String
        "#{branch} could not be moved: the Git host refused the push (#{said.rchop('.')}). The Vintage app must be allowed to " \
        "push to it: let the app bypass every branch protection rule and ruleset that covers it."
      end

      # The commit to test was not taken by the Git host. `said` is the host's own reason.
      def self.refused(said : String) : String
        start = "The Git host refused the commit to test"
        if said.matches?(/without [`'"]?workflows?[`'"]? (?:permission|scope)/i)
          return "#{start}: it changes a GitHub Actions workflow, and the Vintage app may not write those. The app's owner " \
                 "gives it the Workflows permission (read and write) on GitHub and the organization accepts it; then try landing again."
        end
        "#{start}: #{said.rchop('.')}. Change what the host refuses, or allow the Vintage app to push it to vintage/landing/*, " \
        "then try landing again."
      end

      # Not a failure of the change: the branch got it another way, and there is nothing left to do but close the review.
      def self.already_there(branch : String) : String
        "Nothing is left to land: #{branch} already has this change."
      end

      def self.already_there?(entry : LandingEntry) : Bool
        kind(entry.state, entry.failure) == ALREADY
      end

      # The reason a stopped landing counts as, from its state and the sentence stored on it.
      def self.kind(state : String, failure : String?) : String
        return CONFLICT if state == LandingEntry::CONFLICT
        text = failure || ""
        case text
        when /\ANo check reported on /                then NO_CHECKS
        when /\AThe checks? .+ failed on [0-9a-f]+\./ then CHECKS
        when /\AThe checks on .+ did not finish /     then SLOW
        when /\A\S+ could not be moved: /             then PUSH
        when /\AThe Git host refused the commit to /  then REFUSED
        when /\ANothing is left to land: /            then ALREADY
        else                                               OTHER
        end
      end

      def self.shown(paths : Array(String)) : String
        paths.first(5).join(", ") + (paths.size > 5 ? " and #{paths.size - 5} more" : "")
      end

      private def self.short(sha : String) : String
        sha[0, 7]
      end
    end
  end
end
