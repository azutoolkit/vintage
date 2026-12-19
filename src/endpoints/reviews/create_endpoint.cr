module Vintage
  struct Reviews::CreateEndpoint
    include Azu::Endpoint(Reviews::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: create_request.repository)
      # A repository the viewer cannot read is answered like one that does not exist.
      unless repository && access(organization, user).read?(repository)
        return back(organization, "Choose one of #{organization.login}'s repositories.")
      end

      result = Reviews::Submit.new.open(repository, Reviews::Author.user(user), create_request.title, create_request.head,
        create_request.base, create_request.intent, create_request.why, Reviews::Claims.parse(create_request.claims))
      redirect to: "/#{organization.slug}/reviews/#{result.review.number}", status: 303
    rescue ex : Reviews::Refused
      back(organization.not_nil!, ex.message || "That review could not be opened.")
    end

    # Back to the form with what was typed in its short fields.
    private def back(organization : Organization, message : String) : Azu::Response::Empty
      Session.session.flash["error"] = message
      kept = URI::Params.encode({
        "repository" => create_request.repository, "head" => create_request.head,
        "base" => create_request.base, "title" => create_request.title[0, 200],
      })
      redirect to: "/#{organization.slug}/reviews/new?#{kept}", status: 303
    end
  end
end
