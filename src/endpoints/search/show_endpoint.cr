module Vintage
  # Code search across the repositories the viewer can read: `?q=` and the filters `repo`, `path`, `regex`,
  # `exact`, `word`; `?review=<number>` searches that review's repository at its head commit. Read-only.
  struct Search::ShowEndpoint
    include Azu::Endpoint(Search::ShowRequest, Search::ShowPage)
    include Tenancy

    get "/:org/search"

    def call : Search::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repositories = access.readable(Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE)
        .order(full_name: :asc).all)
      asked = show_request
      query = Search::Query.new(asked.q.strip, !asked.regex.empty?, !asked.exact.empty?, !asked.word.empty?, asked.path.strip)
      review = asked.review.lchop("V-").to_i?.try { |number| Review.find_by(organization_id: organization.id.not_nil!, number: number) }
      review = nil unless review && repositories.any? { |repository| repository.id == review.repository_id }
      targets = targets(repositories, asked.repo, review)
      answer = if query.text.empty?
                 nil
               elsif wait = Search::Code.wait("user:#{user.id}")
                 Search::Answer.new([] of Search::Result, refusal: "That is a lot of searches. Try again in #{wait} seconds.")
               else
                 Search::Code.run(query, targets, Repositories::Visibility.for(organization, user))
               end
      Search::ShowPage.new(shell(user, organization, "search", access), organization, query, repositories, asked.repo, review, answer)
    end

    # A review searches its own repository at its head; otherwise the named repository, or all of them.
    # A name that is not a repository the viewer can read searches nothing, as if it did not exist.
    private def targets(repositories : Array(Repository), name : String, review : Review?) : Array(Search::Target)
      if review
        head = Revision.where(review_id: review.id.not_nil!).order(number: :desc).all.find(&.ready?).try(&.head_sha)
        repository = repositories.find { |found| found.id == review.repository_id }
        return repository && head ? [Search::Target.new(repository, head)] : [] of Search::Target
      end
      chosen = name.empty? ? repositories : repositories.select { |repository| repository.name == name }
      chosen.map { |repository| Search::Target.new(repository) }
    end
  end
end
