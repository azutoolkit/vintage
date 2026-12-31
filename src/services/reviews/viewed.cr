require "digest/sha256"

module Vintage
  module Reviews
    # What a reader's "Viewed" mark on a file is about. The marks live in the reader's browser, under the digest
    # given here: a file whose change is the same in the next revision stays viewed, one that changed comes back.
    module Viewed
      SIZE = 24

      # `revision` tells two contents apart where the change itself cannot: a binary file, or one too large to
      # keep, is marked for one revision only.
      def self.digest(change : Diff::FileChange, revision : Revision?) : String
        sha = Digest::SHA256.new
        [change.change, change.old_path || "", change.path].each { |part| sha << part << "\0" }
        sha << (revision.try(&.head_sha) || "") if change.binary || change.too_large || change.hunks.empty?
        change.hunks.each do |hunk|
          sha << "\0"
          hunk.lines.each { |line| sha << line.kind.to_s << "\0" << line.text << "\0" }
        end
        sha.hexfinal[0, SIZE]
      end
    end
  end
end
