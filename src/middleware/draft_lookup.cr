module Vintage
  # Finds the signed-in person's own draft named in the path. Someone else's draft is a 404, like one that
  # does not exist.
  module DraftLookup
    private def draft!(review : Review, user : User) : DraftComment
      id = params["draft"].to_s.to_i64?
      draft = id ? Threads::Drafts.find(review, user, id) : nil
      not_found! unless draft
      draft
    end

    private def draft_back(organization : Organization, review : Review, draft : DraftComment) : String
      number = Revision.find?(draft.revision_id).try(&.number)
      "/#{organization.slug}/reviews/#{review.number}#{number ? "?rev=#{number}" : ""}"
    end
  end
end
