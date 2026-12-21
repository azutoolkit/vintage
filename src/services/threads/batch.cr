module Vintage
  module Threads
    # Sends a person's drafts on a review together: one thread per draft, one more for what they say about the
    # change as a whole, and, when the batch goes to the review's agent, one task per thread that the agent is
    # handed in a single answer.
    class Batch
      SUMMARY_MAX = BODY_MAX

      record Sent, batch : ReviewBatch, threads : Array(ReviewThread)

      # Call `Agents::Tasks.refusal(review, nil, can_write)` first when `to_agent`.
      def send(review : Review, user : User, summary : String = "", to_agent : Bool = false) : Sent
        drafts = Drafts.of(review, user)
        said = summary.gsub("\r\n", "\n").strip
        raise Refused.new("Keep the summary under #{SUMMARY_MAX} characters") if said.size > SUMMARY_MAX
        raise Refused.new("There is nothing to send: add a comment to the batch first.") if drafts.empty? && said.empty?
        revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
        latest = revisions.last? || raise Refused.new("#{review.label} has no revision yet")
        author = Reviews::Author.user(user)
        if to_agent && (again = (drafts.map(&.body) + [said]).compact_map { |text| Agents::Tasks.repeat(review, text) }.first?)
          raise Refused.new(Agents::Tasks.repeated(review, again))
        end

        sent = VintageDB.transaction do
          batch = ReviewBatch.new(review.id.not_nil!, author.name)
          batch.author_user_id = user.id
          batch.to_agent = to_agent
          batch.summary = said.presence
          batch.comments_count = drafts.size + (said.empty? ? 0 : 1)
          batch.save!
          opener = Open.new
          threads = [] of ReviewThread
          threads << opener.call(review, latest, author, said, instruct: to_agent, batch: batch) unless said.empty?
          drafts.each do |draft|
            # A draft written on an earlier revision is posted there, as a comment made then would have been.
            revision = revisions.find { |candidate| candidate.id == draft.revision_id } || latest
            threads << opener.call(review, revision, author, draft.body, draft.path, draft.side, draft.line, to_agent, batch)
          end
          drafts.each(&.delete!)
          Sent.new(batch, threads)
        end.as(Sent)

        Live.review(review, "thread")
        Notify.batch(review, sent.batch)
        review.agent_id.try { |agent| Live.work(agent) } if to_agent
        sent
      end
    end
  end
end
