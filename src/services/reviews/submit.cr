module Vintage
  module Reviews
    # Who is submitting: a person now, an agent once agents connect (the same service serves both).
    record Author, kind : String, name : String, user_id : Int64? = nil, agent_id : Int64? = nil do
      def self.user(user : User) : Author
        new(Review::USER, user.handle.lchop('@'), user.id)
      end
    end

    # A submission that cannot be accepted as written. `message` is shown to the author.
    class Refused < Exception
    end

    # Opens a review for a branch or a commit, or adds a revision to an open one. The diff is read in the
    # background (`Revisions::Derive`): this only records what was asked for.
    class Submit
      TITLE_MAX =   200
      TEXT_MAX  = 8_000

      record Result, review : Review, revision : Revision

      # `head` is a branch name or a commit id; `base` the branch the change is for (the repository's default
      # branch when blank).
      # `pull_number` names the GitHub pull request this review is adopted from.
      def open(repository : Repository, author : Author, title : String, head : String, base : String = "",
               intent : String = "", why : String = "", claims : Array(Claims::Input) = [] of Claims::Input,
               pull_number : Int32? = nil) : Result
        title = title.strip
        head = head.strip
        base = base.strip.presence || repository.default_branch
        raise Refused.new("Give the review a title") if title.empty?
        raise Refused.new("Keep the title under #{TITLE_MAX} characters") if title.size > TITLE_MAX
        raise Refused.new("#{repository.full_name} is no longer available to Vintage") unless repository.state == Repository::ACTIVE
        check_head(head)
        raise Refused.new("“#{base}” is not a branch name") unless Git.branch?(base)
        raise Refused.new("The change and its target are the same branch") if head == base

        result = VintageDB.transaction do
          review = Review.new(repository.organization_id, repository.id.not_nil!, next_number(repository.organization_id),
            title, author.name, base)
          review.intent = intent.strip[0, TEXT_MAX]
          review.why = why.strip[0, TEXT_MAX]
          review.author_kind = author.kind
          review.author_user_id = author.user_id
          review.agent_id = author.agent_id
          review.source_ref = Git.sha?(head) ? nil : head
          if pull_number
            review.origin = Review::GITHUB
            review.pull_number = pull_number
            review.pull_state = "open"
          end
          review.save!
          Claims.store(review, claims)
          Result.new(review, add(review, author, head))
        end.as(Result)
        Background.derive_revision(result.revision.id.not_nil!)
        Live.review(result.review, "revision")
        result
      end

      # A new revision of an open review. A blank `head` means the tip of the review's branch.
      # A revision may change what the change does, so it may say so: a title, intent or reason that is given
      # replaces the review's, and so do claims. What is left blank stays as it was.
      def revise(review : Review, author : Author, head : String = "", title : String = "", intent : String = "",
                 why : String = "", claims : Array(Claims::Input) = [] of Claims::Input) : Result
        raise Refused.new("#{review.label} is #{review.status}; it takes no new revisions") unless review.open?
        head = head.strip.presence || review.source_ref ||
               raise Refused.new("#{review.label} follows no branch: name the commit of the new revision")
        check_head(head)
        raise Refused.new("Keep the title under #{TITLE_MAX} characters") if title.strip.size > TITLE_MAX
        if Revision.where(review_id: review.id.not_nil!, state: Revision::PENDING).exists?
          raise Refused.new("#{review.label} already has a revision being read")
        end

        result = VintageDB.transaction do
          describe(review, title, intent, why, claims)
          Result.new(review, add(review, author, head))
        end.as(Result)
        Background.derive_revision(result.revision.id.not_nil!)
        Live.review(result.review, "revision")
        result
      end

      # Whether the review would say something else with these. `add` saves the review afterwards.
      def self.describes?(review : Review, title : String, intent : String, why : String, claims : Array(Claims::Input)) : Bool
        said = {title.strip[0, TITLE_MAX] => review.title, intent.strip[0, TEXT_MAX] => review.intent, why.strip[0, TEXT_MAX] => review.why}
        !claims.empty? || said.any? { |given, kept| !given.empty? && given != kept }
      end

      private def describe(review : Review, title : String, intent : String, why : String, claims : Array(Claims::Input)) : Nil
        title.strip.presence.try { |given| review.title = given }
        intent.strip.presence.try { |given| review.intent = given[0, TEXT_MAX] }
        why.strip.presence.try { |given| review.why = given[0, TEXT_MAX] }
        return if claims.empty?
        Claim.where(review_id: review.id.not_nil!).delete_all
        Claims.store(review, claims)
      end

      private def check_head(head : String) : Nil
        raise Refused.new("Name the branch or the commit to review") if head.empty?
        return if Git.sha?(head) && head.size == 40
        raise Refused.new("Give the full 40-character commit id, or a branch name") if head.matches?(/\A[0-9a-f]{7,39}\z/)
        raise Refused.new("“#{head}” is not a branch name or a commit id") unless Git.branch?(head)
      end

      private def add(review : Review, author : Author, head : String) : Revision
        number = review.revision_count + 1
        revision = Revision.new(review.id.not_nil!, number, head, author.name)
        revision.save!
        review.revision_count = number
        review.save!
        revision
      end

      # V-numbers count up per organization, without gaps between concurrent submissions.
      private def next_number(organization_id : Int64) : Int32
        VintageDB.exec_query do |connection|
          connection.scalar("UPDATE organizations SET review_counter = review_counter + 1 WHERE id = $1 RETURNING review_counter",
            organization_id).as(Int32)
        end
      end
    end
  end
end
