module Vintage
  # Whether one repository's reviews are mirrored as GitHub pull requests. Owners only: it writes to GitHub.
  struct Repositories::PullRequestsEndpoint
    include Azu::Endpoint(Repositories::PullRequestsRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/repositories/:repo/pull-requests"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: params["repo"].to_s, state: Repository::ACTIVE)
      not_found! unless repository

      if repository.archived
        Session.session.flash["error"] = "#{repository.full_name} is archived on GitHub."
      else
        repository.pull_requests = pull_requests_request.mirror == "on"
        repository.save!
        if repository.pull_requests
          # What is open on either side now gets its counterpart.
          Review.where(repository_id: repository.id.not_nil!, status: Review::OPEN).all.each { |review| Background.mirror_pull(review.id.not_nil!) }
          Background.sync_pulls(repository.id.not_nil!)
          Session.session.flash["notice"] = "Reviews of #{repository.full_name} are mirrored as pull requests."
        else
          Session.session.flash["notice"] = "#{repository.full_name} no longer mirrors pull requests. The ones that exist stay as they are."
        end
      end
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end
  end
end
