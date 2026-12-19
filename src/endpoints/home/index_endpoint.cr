module Vintage
  # `/` has no page of its own: a visitor goes to the sign-in page, a signed-in user to their work.
  struct Home::IndexEndpoint
    include Azu::Endpoint(Home::IndexRequest, Azu::Response::Empty)
    include Authentication

    get "/"

    def call : Azu::Response::Empty
      redirect to: current_user ? SocialAuth::AFTER_SIGN_IN : "/login", status: 303
    end
  end
end
