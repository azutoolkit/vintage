module Vintage
  # Finds the thread named in the path, inside the review named in the path.
  module ThreadLookup
    private def thread!(review : Review) : ReviewThread
      id = params["thread"].to_s.to_i64?
      thread = id ? ReviewThread.find_by(id: id, review_id: review.id.not_nil!) : nil
      not_found! unless thread
      thread
    end

    # The page the thread is on: the revision it sits on, scrolled to it.
    private def thread_path(organization : Organization, review : Review, thread : ReviewThread) : String
      number = Revision.find?(thread.revision_id).try(&.number)
      "/#{organization.slug}/reviews/#{review.number}#{number ? "?rev=#{number}" : ""}#thread-#{thread.id}"
    end
  end
end
