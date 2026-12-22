module Vintage
  module Conflicts
    # Merges the target branch into a review's own branch, with a person's answers where Git could not decide, and makes
    # the commit a revision. The one place that pushes to a branch Vintage does not own: a compare-and-swap that adds a
    # commit on top of what the person saw, never a force push.
    class Commit
      class Refused < Exception
      end

      MOVED = "%s moved while you were deciding. Nothing was committed. Your answers are kept where the lines are still the same."

      # Why these conflicts cannot be resolved in Vintage by someone who may write (`can_write`) or not; nil when they can.
      def self.refusal(review : Review, repository : Repository, reading : Reading, can_write : Bool) : String?
        return "This review is #{review.status}." unless review.open?
        return "There is nothing to resolve." if reading.clean?
        return "Resolving needs write access to #{repository.full_name} on GitHub." unless can_write
        return "#{repository.full_name} is archived on GitHub." if repository.archived
        return "#{repository.full_name} is no longer available to Vintage." unless repository.state == Repository::ACTIVE
        branch = review.source_ref.presence || return "This review follows a commit, not a branch, so there is nowhere to put the result."
        if branch.starts_with?("vintage/") || branch.in?(repository.default_branch, review.base_ref)
          return "Vintage does not commit to #{branch}."
        end
        return "Someone who sees every file that conflicts has to resolve this review." if reading.hidden > 0
        "Not every file that conflicts can be resolved here, so all of them are resolved on your machine." unless reading.whole?
      end

      def initialize(@organization : Organization, @repository : Repository, @review : Review, @user : User,
                     @visibility : Repositories::Visibility, @host : Hosts::Host = Hosts.current)
        @mirror = Git::Mirror.for(@repository)
      end

      # `head` and `target` are the commits the person saw merged.
      def run(head : String, target : String, can_write : Bool) : Nil
        remote = @host.remote(@organization, @repository)
        @mirror.fetch(remote)
        reading = Reading.new(@review, @repository, @visibility)
        check(reading, head, target, can_write)
        branch = @review.source_ref.not_nil!

        draft = Draft.find(@review, @user)
        resolution = Resolution.new(@repository, reading, Draft.answers(draft, reading))
        unless draft && resolution.done?
          left = resolution.undecided
          raise Refused.new("#{left} #{left == 1 ? "conflict is" : "conflicts are"} still undecided.")
        end

        commit = @mirror.commit_tree(resolution.tree, [head, target], message(resolution, branch), name, "#{name}@users.noreply.github.com")
        # Written down before the push: GitHub may tell about the new commit before the push has returned, and by then it
        # must be known who wrote it.
        raise Refused.new("This resolution is already being committed.") unless claim(draft, resolution, commit)
        push(remote, draft, commit, branch, head)
        retire
        revise
      end

      # The commit is on the branch, so nothing here may say otherwise. Where it cannot be made a revision now (another one
      # is being read, or arrived this instant), the push itself does it, as everybody's does: by webhook or poller.
      private def revise : Nil
        # Read again: the webhook may have added a revision since this request began.
        Reviews::Submit.new.revise(Review.find!(@review.id.not_nil!), Reviews::Author.user(@user))
      rescue ex
        Log.warn { "conflicts: #{@review.label} was resolved, its revision is left to the push (#{ex.message})" }
      end

      private def check(reading : Reading, head : String, target : String, can_write : Bool) : Nil
        raise Refused.new(MOVED % "The review") unless reading.head == head
        raise Refused.new(MOVED % @review.base_ref) unless reading.target == target
        Commit.refusal(@review, @repository, reading, can_write).try { |why| raise Refused.new(why) }
        raise Refused.new(MOVED % @review.source_ref) unless @mirror.branch(@review.source_ref.not_nil!) == head
      end

      # Turns the draft into the record of `commit`. False when another request already did: one statement decides it
      # (`update_all` reads the ids before it writes, so two requests could both win).
      private def claim(draft : ConflictResolution, resolution : Resolution, commit : String) : Bool
        won = VintageDB.exec_query do |connection|
          connection.query_one?("UPDATE conflict_resolutions SET answers = $2, typed = $3, commit_sha = $4, updated_at = now() " \
                                "WHERE id = $1 AND commit_sha = '' RETURNING id",
            draft.id.not_nil!, resolution.answers.to_json, resolution.typed?, commit, as: Int64)
        end
        !won.nil?
      end

      private def push(remote : Git::Remote, draft : ConflictResolution, commit : String, branch : String, head : String) : Nil
        return if @mirror.advance(remote, commit, branch, head)
        release(draft, commit)
        raise Refused.new(MOVED % branch)
      rescue ex : Git::Refused
        release(draft, commit)
        raise Refused.new("GitHub refused the commit: #{ex.reason}. Your answers are kept. Resolve the conflicts on your machine, or ask someone who may push to #{branch}.")
      rescue ex : Git::Error
        # The answer was lost, which does not say the push was: the branch does.
        return if arrived?(remote, commit, branch)
        release(draft, commit)
        raise ex
      end

      private def arrived?(remote : Git::Remote, commit : String, branch : String) : Bool
        @mirror.fetch(remote)
        @mirror.branch(branch) == commit
      end

      # Nothing was pushed: the answers are a draft again.
      private def release(draft : ConflictResolution, commit : String) : Nil
        claimed = ConflictResolution.where(id: draft.id.not_nil!, commit_sha: commit)
        if Draft.find(@review, @user)
          claimed.delete_all
        else
          claimed.update_all(typed: false, commit_sha: "", updated_at: Time.utc)
        end
      end

      # An agent that was asked to resolve the same conflicts has nothing left to do.
      private def retire : Nil
        AgentTask.where(review_id: @review.id.not_nil!, kind: AgentTask::CONFLICT, state: [AgentTask::QUEUED, AgentTask::CLAIMED]).all
          .each { |task| Agents::Tasks.withdraw(task, name) }
      end

      private def message(resolution : Resolution, branch : String) : String
        "Merge #{@review.base_ref} into #{branch}\n\nConflicts resolved in Vintage: #{Draft.summary(resolution.answers.values, @review.base_ref)}.\n"
      end

      # Never the email of a local account: a commit is read by whoever reads the repository.
      private def name : String
        @user.login.presence || "vintage-user"
      end
    end
  end
end
