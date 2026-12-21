require "azu/runs"

module Vintage
  module Agents
    # What a watch runs on: the task and how long the agent may be quiet.
    struct WatchInput
      include JSON::Serializable

      getter task_id : Int64
      getter quiet_ms : Int64

      def initialize(@task_id : Int64, @quiet_ms : Int64)
      end
    end

    # One round of a watch: asks `Quiet.check`, and answers true when the watch should wait again.
    class CheckActivity
      def perform(input : WatchInput, context : JoobQPro::Workflows::ActivityContext) : Bool
        Quiet.check(input.task_id, Azu::Clock.now, input.quiet_ms.milliseconds).again?
      end
    end

    # The watch of one claim: wait `quiet`, check, and wait again for as long as the agent keeps saying something.
    # It is a run on azu/runs (Redis), so it survives a restart of the worker and shows in `azu runs:list`.
    module Watch
      NAME = "agent-task"

      def self.define(name : String, quiet : Time::Span) : JoobQPro::Workflows::Blueprint
        Azu::Runs.define name do
          timer :quiet, for: quiet
          step :check, CheckActivity, retry: retry_policy(attempts: 3)
          continue_as_new only_if: output(:check)
        end
      end

      # The run id of `task`'s current claim: a claim is watched once, and a released task's next claim anew.
      def self.id(task : AgentTask) : String
        "#{NAME}-#{task.id}-#{task.releases || 0}"
      end

      # Starts the watch of `task`'s claim (once) and keeps its id on the task.
      # `name` and `quiet` are for the specs, which watch on a definition with a timer of milliseconds.
      def self.start(task : AgentTask, quiet : Time::Span = Quiet.after, name : String = NAME) : String
        actor = Azu::Runs::Actor.new("agent:#{task.agent_id}", agent: true)
        input = WatchInput.new(task.id.not_nil!, quiet.total_milliseconds.to_i64)
        run = Azu::Runs.start(name, input, actor: actor, id: id(task).sub(NAME, name))
        AgentTask.where(id: task.id.not_nil!).update_all(run_id: run)
        task.run_id = run
        run
      end
    end

    Watch.define(Watch::NAME, Quiet.after)
  end
end
