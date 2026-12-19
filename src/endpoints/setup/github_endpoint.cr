module Vintage
  # The page whose one button posts the app manifest to GitHub. Only for a browser that passed the setup form.
  struct Setup::GithubEndpoint
    include Azu::Endpoint(Setup::GithubRequest, Setup::GithubPage)

    get "/setup/github"

    def call : Setup::GithubPage
      owner = github_request.owner
      state = context.request.cookies[Setup::State::COOKIE]?.try(&.value)
      ready = Setup::State.valid?(state, state) && !GitHub::Credentials.configured? &&
              (owner.empty? || GitHub::Manifest.valid_login?(owner))
      unless ready
        status 303
        header "Location", "/setup"
        return Setup::GithubPage.new(owner, nil)
      end

      header "Cache-Control", "no-store"
      Setup::GithubPage.new(owner, state)
    end
  end
end
