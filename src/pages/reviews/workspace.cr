module Vintage
  # What the review workspace shows for one request: the review, the revision picked, and the files to draw,
  # either the revision's own change or what changed since an earlier revision.
  class Reviews::Workspace
    # Diff rows drawn on one page. Files past the budget show their header and a link to open them alone.
    ROW_BUDGET = 4_000

    # One file on the page. `collapsed` files are mechanical ones shown closed next to changes that need reading.
    record Shown, id : Int64?, anchor : String, change : Diff::FileChange, drawn : Bool,
      tags : Array(String) = [] of String, risk : Semantic::Risk = Semantic::Risk::Medium, collapsed : Bool = false

    getter review : Review
    getter repository : Repository
    getter revisions : Array(Revision)
    # The revision on screen; nil only for a review whose first revision row is missing.
    getter selected : Revision?
    # Set when the page shows what changed from this revision to `selected`.
    getter from : Revision?
    getter files : Array(Shown)
    # Every file of the selected revision, whatever the page is limited to: what claims are checked against.
    getter stored : Array(Shown)
    getter claims : Array(Claims::Checked)
    # The lines that claims point at outside the diff, read from Git. Empty while two revisions are compared.
    getter peeks : Array(Peek::Found)
    getter? base_moved : Bool = false
    getter? truncated : Bool = false
    # The one file the page is limited to.
    getter? focused : Bool = false
    getter error : String?
    # How many files of the selected revision the viewer may not see (`Repositories::Visibility`).
    getter hidden : Int32 = 0
    getter visibility : Repositories::Visibility

    def initialize(@review : Review, @repository : Repository, @revisions : Array(Revision), @selected : Revision?,
                   @from : Revision?, file_id : Int64? = nil,
                   visibility : Repositories::Visibility = Repositories::Visibility.everything)
      @visibility = visibility.on(@review)
      @files = [] of Shown
      @stored = [] of Shown
      @claims = [] of Claims::Checked
      @peeks = [] of Peek::Found
      load(file_id)
      claims = Claim.where(review_id: @review.id.not_nil!).order(position: :asc).all
      @claims = Claims.check(claims.select { |claim| @visibility.visible?(@repository, claim.path) }, @stored)
      if (selected = @selected) && !comparing?
        @peeks = Peek.for(@repository, selected, @claims, @stored)
      end
    end

    # The highest risk among the files on the page.
    def risk : Semantic::Risk
      files.max_of?(&.risk) || Semantic::Risk::Low
    end

    # The hunks the page steps through: those at the page's highest risk, none when all of it is mechanical.
    def stepper : DiffHtml::Stepper
      level = risk
      total = level.low? ? 0 : files.sum { |shown| shown.drawn ? shown.change.hunks.count { |hunk| DiffHtml::Stepper.counts?(hunk, level) } : 0 }
      DiffHtml::Stepper.new(level, total)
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
      Revisions::Classify.refresh(selected)
      Intent.refresh(selected, @review)
      stored(selected, file_id)
      if from = @from
        compare(from, selected)
      end
    end

    private def stored(revision : Revision, file_id : Int64?) : Nil
      records = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all
      seen = records.select { |record| @visibility.visible?(@repository, record.path, record.old_path) }
      @hidden = records.size - seen.size
      records = seen
      @truncated = revision.truncated
      @stored = arrange(records.map do |record|
        {record.id, "f#{record.id}", record.to_change, Semantic::Tag.split(record.tags), Semantic::Risk.from(record.risk)}
      end)
      @files = @stored
      if file_id && (only = @stored.find { |shown| shown.id == file_id })
        @files = [only.copy_with(drawn: true, collapsed: false)]
        @focused = true
      end
    end

    # Riskiest files first, each group in Git's order, and the page's row budget spent in that order.
    private def arrange(files : Array({Int64?, String, Diff::FileChange, Array(String), Semantic::Risk})) : Array(Shown)
      mixed = files.any? { |file| !file[4].low? }
      budget = ROW_BUDGET
      files.sort_by { |file| -file[4].value }.map do |id, anchor, change, tags, risk|
        rows = DiffHtml.rows(change.hunks)
        drawn = rows <= budget
        budget -= rows if drawn
        Shown.new(id, anchor, change, drawn, tags, risk, collapsed: mixed && risk.low?)
      end
    end

    private def compare(from : Revision, to : Revision) : Nil
      result = Revisions::Compare.new.between(repository, from, to)
      @base_moved = result.base_moved
      @truncated = result.truncated
      changed = result.files.select { |change| @visibility.visible?(@repository, change.path, change.old_path) }
      results = Semantic::Classifier.classify(changed)
      @files = arrange(changed.map_with_index do |change, index|
        classified = results[index]
        {nil.as(Int64?), "c#{index}", change.copy_with(hunks: classified.hunks), classified.tags, classified.risk}
      end)
    rescue ex : Git::Error | Diff::ParseError
      Log.error { "Comparing #{review.label} #{from.label}..#{to.label}: #{ex.message}" }
      @error = "Vintage could not compare #{from.label} with #{to.label}."
    end
  end
end
