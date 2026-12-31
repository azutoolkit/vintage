module Vintage
  # Whether open reviews still merge into the branches they are for. `Detect` finds out as soon as either side
  # moves, so nobody approves a change, or waits in the landing queue with one, that cannot land.
  #
  # It informs: a landing merges for itself (`Landing::Orchestrator`) and never reads what is stored here.
  module Conflicts
    # The conflict `revision` has with its target branch; nil when it merges, or has not been checked.
    def self.of(review : Review, revision : Revision?) : ReviewConflict?
      return unless revision && review.open?
      ReviewConflict.find_by(review_id: review.id.not_nil!, revision_id: revision.id.not_nil!, state: ReviewConflict::CONFLICT)
    end

    # Whether `revision` was merged with its target branch and nothing conflicted. False also when nobody has looked.
    def self.clean?(review : Review, revision : Revision) : Bool
      review.open? && ReviewConflict.where(review_id: review.id.not_nil!, revision_id: revision.id.not_nil!, state: ReviewConflict::CLEAN).exists?
    end

    # Those of `revisions` (by id) that conflict: for a list of reviews.
    def self.among(revisions : Array(Revision)) : Set(Int64)
      return Set(Int64).new if revisions.empty?
      ReviewConflict.where(revision_id: revisions.map(&.id.not_nil!), state: ReviewConflict::CONFLICT).all.map(&.revision_id).to_set
    end
  end
end
