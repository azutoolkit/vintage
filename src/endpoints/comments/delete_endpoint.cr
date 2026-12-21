module Vintage
  # Deletes a comment: its author may, and the organization's owners.
  struct Comments::DeleteEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include ThreadLookup

    post "/:org/reviews/:number/threads/:thread/comments/:comment/delete"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      review, _ = review!(organization, access(organization, user))
      thread = thread!(review)
      id = params["comment"].to_s.to_i64?
      comment = id ? Comment.find_by(id: id, thread_id: thread.id.not_nil!) : nil
      not_found! unless comment
      back = thread_path(organization, review, thread)

      if !Threads::Delete.may?(comment, user, allowed?(organization, OrganizationPolicy, :admin?))
        Session.session.flash["error"] = "Only whoever wrote a comment, or an owner of #{organization.login}, can delete it."
      else
        begin
          back = back.split('#').first + "#threads" if Threads::Delete.new.call(review, comment, user.handle.lchop('@'))
          Session.session.flash["notice"] = "Comment deleted."
        rescue ex : Threads::Refused
          Session.session.flash["error"] = ex.message || "The comment was not deleted."
        end
      end
      redirect to: back, status: 303
    end
  end
end
