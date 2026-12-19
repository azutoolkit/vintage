require "cql"

# One changed file of a revision. `hunks` holds `Vintage::Diff::Hunk`s as JSON.
class RevisionFile
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :revision_files

  property revision_id : Int64
  property position : Int32
  property path : String
  property old_path : String?
  property change : String
  property additions : Int32 = 0
  property deletions : Int32 = 0
  property is_binary : Bool = false
  property too_large : Bool = false
  property hunks : JSON::Any?
  property risk : String?
  property tags : String?

  def initialize(@revision_id : Int64, @position : Int32, @path : String, @change : String)
  end

  def self.from(revision_id : Int64, position : Int32, file : Vintage::Diff::FileChange) : RevisionFile
    record = new(revision_id, position, file.path, file.change)
    record.old_path = file.old_path
    record.additions = file.additions
    record.deletions = file.deletions
    record.is_binary = file.binary
    record.too_large = file.too_large
    record.hunks = file.hunks.empty? ? nil : Vintage::Diff::FileChange.hunks_json(file.hunks)
    record
  end

  # Takes the classifier's result for this file: the tags of each hunk, and the file's own tags and risk.
  def classified(result : Vintage::Semantic::Classifier::Result) : Nil
    self.hunks = result.hunks.empty? ? nil : Vintage::Diff::FileChange.hunks_json(result.hunks)
    self.risk = result.risk.key
    self.tags = Vintage::Semantic::Tag.join(result.tags)
  end

  def to_change : Vintage::Diff::FileChange
    Vintage::Diff::FileChange.new(path, old_path, change, additions, deletions, is_binary, too_large,
      Vintage::Diff::FileChange.hunks_from(hunks))
  end
end
