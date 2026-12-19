module Vintage
  module Reviews
    # The open reviews of an organization that one person can read, newest activity first, each with its
    # repository and its latest revision.
    class Listing
      LIMIT = 300

      record Row, review : Review, repository : Repository, revision : Revision?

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
        unless ids.empty?
          Revision.where(review_id: ids).order(number: :asc).all.each { |revision| latest[revision.review_id] = revision }
        end
        pairs.map { |review, repository| Row.new(review, repository, latest[review.id.not_nil!]?) }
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
