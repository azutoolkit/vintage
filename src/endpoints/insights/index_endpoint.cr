module Vintage
  # How changes move through the repositories the viewer can read: how long they take, why landings stop,
  # which teams are waited on. Read-only.
  struct Insights::IndexEndpoint
    include Azu::Endpoint(Insights::IndexRequest, Insights::IndexPage)
    include Tenancy

    get "/:org/insights"

    def call : Insights::IndexPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repositories = access.readable(Repository.where(organization_id: organization.id.not_nil!, state: Repository::ACTIVE)
        .order(full_name: :asc).all)
      days = index_request.days.to_i? || 30
      days = 30 unless Insights::DAYS.includes?(days)
      name = index_request.repo
      unless name.empty?
        repositories = repositories.select { |repository| repository.name == name }
        not_found! if repositories.empty?
      end
      report = Insights.for(organization, repositories, Insights::Window.last(days))
      Insights::IndexPage.new(shell(user, organization, "insights", access), organization, report, name)
    end
  end
end
