module Vintage
  module Threads
    # The threads of a review as one page shows them: where each one sits in the diff on screen, what the
    # agent is doing about it, and what the viewer may do.
    class Board
      record Entry, thread : ReviewThread, comments : Array(Comment), task : AgentTask?, rounds : Int32,
        revision : Revision?, row : String, can_resolve : Bool, instruct_refusal : String?

      getter entries : Array(Entry)
      getter review : Review
      getter? can_write : Bool
      # Threads on files the viewer may not see.
      getter hidden : Int32 = 0
      # The viewer's own comments not sent yet, with the diff row each sits under on this page.
      getter drafts : Array({DraftComment, String})
      # The batches the threads on this page were sent in.
      getter batches : Hash(Int64, ReviewBatch)
      getter viewer : User
      # An owner of the organization: may delete anyone's comment.
      getter? admin : Bool

      def initialize(@review : Review, view : Reviews::Workspace, user : User, @can_write : Bool, @admin : Bool = false)
        @viewer = user
        @drafts = Drafts.of(@review, user).map { |draft| {draft, row(view, draft.revision_id, draft.path, draft.side, draft.line, false)} }
        id = @review.id.not_nil!
        threads = ReviewThread.where(review_id: id).order(id: :asc).all
        # A thread on a file the viewer may not see says what is in it.
        all = threads.size
        threads = threads.select { |thread| view.visibility.visible?(view.repository, thread.path, thread.origin_path) }
        @hidden = all - threads.size
        comments = threads.empty? ? [] of Comment : Comment.where(review_id: id).order(id: :asc).all
        tasks = threads.empty? ? [] of AgentTask : AgentTask.where(review_id: id).order(id: :asc).all
        by_thread = comments.group_by(&.thread_id)
        tasks_by_thread = tasks.group_by(&.thread_id)
        revisions = view.revisions.index_by(&.id.not_nil!)

        @entries = threads.map do |thread|
          own = tasks_by_thread[thread.id]? || [] of AgentTask
          Entry.new(thread, by_thread[thread.id.not_nil!]? || [] of Comment, own.last?, own.size,
            revisions[thread.revision_id]?, row(thread, view),
            Threads.may_resolve?(thread, @review, user, @can_write),
            instruct_refusal(thread, own))
        end
        ids = threads.compact_map(&.batch_id).uniq!
        @batches = ids.empty? ? {} of Int64 => ReviewBatch : ReviewBatch.where(id: ids).all.index_by(&.id.not_nil!)
        # Open threads first, in the order they were started.
        @entries.sort_by! { |entry| {entry.thread.open? ? 0 : 1, entry.thread.id.not_nil!} }
      end

      def open_count : Int32
        entries.count(&.thread.open?)
      end

      # Whether the viewer can hand a new thread to the review's agent.
      def can_instruct? : Bool
        Agents::Tasks.refusal(review, nil, can_write?).nil?
      end

      # The same answer `Agents::Tasks.refusal` gives, without asking the database once per thread.
      private def instruct_refusal(thread : ReviewThread, tasks : Array(AgentTask)) : String?
        general = Agents::Tasks.refusal(review, nil, can_write?)
        return general if general
        return "#{review.author_name} has not answered the last instruction in this thread yet." if tasks.any?(&.live?)
        if tasks.size >= Agents::Tasks::MAX_ROUNDS
          return "#{review.author_name} has had #{Agents::Tasks::MAX_ROUNDS} attempts in this thread. A person takes it from here."
        end
        nil
      end

      def may_delete?(comment : Comment) : Bool
        Delete.may?(comment, viewer, admin?)
      end

      # The id of the diff row the thread sits under on this page; empty when its line is not drawn here.
      private def row(thread : ReviewThread, view : Reviews::Workspace) : String
        row(view, thread.revision_id, thread.path, thread.side, thread.line, thread.outdated)
      end

      private def row(view : Reviews::Workspace, revision_id : Int64, path : String?, side : String, line : Int32?, outdated : Bool) : String
        selected = view.selected
        return "" unless selected && path && line && !outdated && revision_id == selected.id
        # Between two revisions the old side is the earlier revision, not what the change removes.
        return "" if view.comparing? && side == ReviewThread::OLD_SIDE
        shown = view.files.find { |file| file.change.path == path && file.drawn } || return ""
        Anchor.row(shown.change.hunks, side, line) ? Anchor.id(shown.anchor, side, line) : ""
      end
    end
  end
end
