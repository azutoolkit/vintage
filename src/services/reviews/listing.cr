module Vintage
  module Reviews
    # The open reviews of an organization that one person can read, riskiest first and then by latest
    # activity, each with its repository, its latest revision and the latest revision that has been read.
    class Listing
      LIMIT = 300
      # Revisions classified by older rules that one request brings up to date.
      REFRESH = 25

      # `rated` is the latest revision whose diff has been read: the one the risk comes from.
      # `conflicts` when the revision to approve does not merge into its target branch (`Conflicts`).
      record Row, review : Review, repository : Repository, revision : Revision?, rated : Revision?, conflicts : Bool = false do
        # nil while no revision of the review has been read.
        def risk : Semantic::Risk?
          rated.try { |revision| revision.risk ? Semantic::Risk.from(revision.risk) : nil }
        end

        # The revision an approval would go to: the latest one once it has been read.
        def target : Revision?
          rated if rated && (revision.try(&.id) == rated.try(&.id) || revision.try(&.failed?))
        end
      end

      def initialize(@organization : Organization, @access : Repositories::Access)
      end

      def open_count : Int32
        readable_open.size
      end

      # `repository_name` narrows the list to one repository.
      def open(repository_name : String? = nil) : Array(Row)
        pairs = readable_open
        pairs = pairs.select { |_, repository| repository.name == repository_name } if repository_name
        ids = pairs.map { |review, _| review.id.not_nil! }
        latest = {} of Int64 => Revision
        rated = {} of Int64 => Revision
        unless ids.empty?
          Revision.where(review_id: ids).order(number: :asc).all.each do |revision|
            latest[revision.review_id] = revision
            rated[revision.review_id] = revision if revision.ready?
          end
        end
        rated.each_value.select { |revision| revision.classified < Semantic::VERSION }.first(REFRESH).each do |revision|
          Revisions::Classify.refresh(revision)
        end
        conflicting = Conflicts.among(rated.values)
        rows = pairs.map do |review, repository|
          read = rated[review.id.not_nil!]?
          Row.new(review, repository, latest[review.id.not_nil!]?, read, !read.nil? && conflicting.includes?(read.id.not_nil!))
        end
        # Stable: within one risk the order stays "latest activity first".
        rows.sort_by! { |row| -(row.risk.try(&.value) || -1) }
      end

      # The repositories that have an open review the viewer can read, by name.
      def repositories : Array(Repository)
        readable_open.map { |_, repository| repository }.uniq!(&.id).sort_by!(&.name)
      end

      private def readable_open : Array({Review, Repository})
        @readable_open ||= begin
          reviews = Review.where(organization_id: @organization.id.not_nil!, status: Review::OPEN)
            .order(updated_at: :desc).limit(LIMIT).all
          repositories = {} of Int64 => Repository
          unless reviews.empty?
            Repository.where(id: reviews.map(&.repository_id).uniq!).all.each { |repository| repositories[repository.id.not_nil!] = repository }
          end
          reviews.compact_map do |review|
            repository = repositories[review.repository_id]?
            repository && @access.read?(repository) ? {review, repository} : nil
          end
        end
      end

      @readable_open : Array({Review, Repository})?
    end
  end
end
