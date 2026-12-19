module Vintage
  # What the review workspace shows for one request: the review, the revision picked, and the files to draw,
  # either the revision's own change or what changed since an earlier revision.
  class Reviews::Workspace
    # Diff rows drawn on one page. Files past the budget show their header and a link to open them alone.
    ROW_BUDGET = 4_000

    record Shown, id : Int64?, anchor : String, change : Diff::FileChange, drawn : Bool

    getter review : Review
    getter repository : Repository
    getter revisions : Array(Revision)
    # The revision on screen; nil only for a review whose first revision row is missing.
    getter selected : Revision?
    # Set when the page shows what changed from this revision to `selected`.
    getter from : Revision?
    getter files : Array(Shown)
    getter? base_moved : Bool = false
    getter? truncated : Bool = false
    # The one file the page is limited to.
    getter? focused : Bool = false
    getter error : String?

    def initialize(@review : Review, @repository : Repository, @revisions : Array(Revision), @selected : Revision?,
                   @from : Revision?, file_id : Int64? = nil)
      @files = [] of Shown
      load(file_id)
    end

    def latest : Revision?
      revisions.last?
    end

    def latest_ready : Revision?
      revisions.reverse.find(&.ready?)
    end

    def comparing? : Bool
      !from.nil?
    end

    def additions : Int32
      files.sum(&.change.additions)
    end

    def deletions : Int32
      files.sum(&.change.deletions)
    end

    private def load(file_id : Int64?) : Nil
      selected = @selected
      return unless selected && selected.ready?
      if from = @from
        compare(from, selected)
      else
        stored(selected, file_id)
      end
    end

    private def stored(revision : Revision, file_id : Int64?) : Nil
      records = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all
      if file_id && (only = records.find { |record| record.id == file_id })
        records = [only]
        @focused = true
      end
      @truncated = revision.truncated
      budget = focused? ? Int32::MAX : ROW_BUDGET
      @files = records.map do |record|
        change = record.to_change
        rows = DiffHtml.rows(change.hunks)
        drawn = rows <= budget
        budget -= rows if drawn
        Shown.new(record.id, "f#{record.id}", change, drawn)
      end
    end

    private def compare(from : Revision, to : Revision) : Nil
      result = Revisions::Compare.new.between(repository, from, to)
      @base_moved = result.base_moved
      @truncated = result.truncated
      budget = ROW_BUDGET
      @files = result.files.map_with_index do |change, index|
        rows = DiffHtml.rows(change.hunks)
        drawn = rows <= budget
        budget -= rows if drawn
        Shown.new(nil, "c#{index}", change, drawn)
      end
    rescue ex : Git::Error | Diff::ParseError
      Log.error { "Comparing #{review.label} #{from.label}..#{to.label}: #{ex.message}" }
      @error = "Vintage could not compare #{from.label} with #{to.label}."
    end
  end
end
