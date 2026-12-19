module Vintage
  # "Revert": opens a review that takes one commit back out of the default branch. Needs write access.
  struct Reverts::CreateEndpoint
    include Azu::Endpoint(Reverts::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/landing/:repo/reverts"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: params["repo"].to_s, state: Repository::ACTIVE)
      not_found! unless repository && access.read?(repository)
      back = "/#{organization.slug}/landing/#{repository.name}"

      unless access.write?(repository)
        Session.session.flash["error"] = "Reverting needs write access to #{repository.full_name} on GitHub."
        return redirect to: back, status: 303
      end
      review = Landing::Revert.new(organization, repository).open(create_request.sha, user)
      Session.session.flash["notice"] = "#{review.label} reverts #{create_request.sha[0, 7]}. It lands as soon as it has its approvals and its checks."
      redirect to: "/#{organization.slug}/reviews/#{review.number}", status: 303
    rescue ex : Landing::Revert::Refused
      Session.session.flash["error"] = ex.message || "That commit cannot be reverted here."
      redirect to: back || "/", status: 303
    rescue ex : Git::Error
      Log.warn { "landing: revert in #{params["repo"]} failed (#{ex.message})" }
      Session.session.flash["error"] = "Git could not build the revert. Nothing was changed."
      redirect to: back || "/", status: 303
    end
  end
end
