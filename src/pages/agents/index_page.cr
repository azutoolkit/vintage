module Vintage
  struct Agents::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    # What each tool is for, in the words of the page.
    TOOLS = {
      "vintage_list_repositories"   => "See the repositories it was given",
      "vintage_submit_changeset"    => "Open a review or add a revision, with its intent and claims",
      "vintage_get_review_feedback" => "Read threads, policy status and landing state",
      "vintage_wait_for_work"       => "Wait for the next instruction assigned to it",
      "vintage_report_progress"     => "Post a status line that reviewers see live",
      "vintage_reply_to_thread"     => "Answer a reviewer",
      "vintage_request_land"        => "Ask for a review to be landed once its policy is satisfied",
    }

    STRIKES = {
      AgentStrike::REVERT    => "was reverted",
      AgentStrike::RED       => "turned the default branch red",
      AgentStrike::WITHDRAWN => "withdrawn",
    }

    def initialize(@shell : Shell::Data, @organization : Organization, @admin : Bool, @selected : String,
                   @token : String?, @messages : Hash(String, String), @viewer : Int64? = nil)
    end

    def render_html : String
      id = @organization.id.not_nil!
      agents = Agent.where(organization_id: id).order(name: :asc).all
      repositories = Repository.where(organization_id: id, state: Repository::ACTIVE).order(name: :asc).all
      allowed = agents.empty? ? [] of AgentRepository : AgentRepository.where(agent_id: agents.map(&.id.not_nil!)).all
      names = repositories.to_h { |repository| {repository.id.not_nil!, repository.name} }
      scopes = allowed.group_by(&.agent_id).transform_values { |rows| rows.compact_map { |row| names[row.repository_id]? }.sort! }
      reviews = agents.empty? ? [] of Review : Review.where(agent_id: agents.map(&.id.not_nil!), status: Review::OPEN).all
      tasks = agents.empty? ? [] of AgentTask : AgentTask.where(agent_id: agents.map(&.id.not_nil!), state: [AgentTask::QUEUED, AgentTask::CLAIMED]).all
      chosen = agents.find { |agent| agent.name == @selected }
      adding = @admin && (@selected == "new" || agents.empty?)
      base = "/#{@organization.slug}/settings/agents"

      view data: Shell.with(@shell, {
        "admin"        => @admin,
        "messages"     => @messages,
        "base"         => base,
        "events"       => "#{base}/events",
        "agents"       => agents.map { |agent| row(agent, scopes, reviews, tasks, base, chosen) },
        "adding"       => adding,
        "members"      => members(chosen),
        "repositories" => repositories.map { |repository| {"id" => repository.id.to_s, "name" => repository.name, "checked" => checked?(chosen, allowed, repository)} },
        "detail"       => chosen ? detail(chosen, scopes, base) : {"shown" => false},
        "tools"        => Mcp::TOOL_NAMES.map { |name| {"name" => name, "does" => TOOLS[name]? || ""} },
        "mcp_url"      => Address.mcp,
      })
    end

    private def row(agent : Agent, scopes, reviews : Array(Review), tasks : Array(AgentTask), base : String, chosen : Agent?)
      id = agent.id.not_nil!
      open = reviews.count { |review| review.agent_id == id }
      own = tasks.select { |task| task.agent_id == id }
      working = own.find { |task| task.state == AgentTask::CLAIMED }
      queued = own.count { |task| task.state == AgentTask::QUEUED }
      {
        "name"       => agent.name,
        "initials"   => Glance.initials(agent.name),
        "href"       => "#{base}?agent=#{agent.name}",
        "selected"   => chosen.try(&.id) == id,
        "supervisor" => "@#{agent.supervisor_login}",
        "repos"      => agent.all_repositories ? "all repositories" : (scopes[id]? || [] of String).join(", ").presence || "none",
        "work"       => work(open, queued),
        "state"      => state(agent, working.try { |task| reviews.find { |review| review.id == task.review_id }.try(&.label) }),
        "online"     => agent.online?,
        "revoked"    => !agent.active?,
        "seen_at"    => agent.last_seen_at,
        "revoked_at" => agent.revoked_at,
      }
    end

    # "online", "working", "offline", "never" or "revoked": the template words each one.
    private def state(agent : Agent, working_on : String?) : Hash(String, String)
      kind = if !agent.active?
               "revoked"
             elsif agent.last_seen_at.nil?
               "never"
             elsif agent.online?
               working_on ? "working" : "online"
             else
               "offline"
             end
      {"kind" => kind, "review" => working_on || ""}
    end

    private def work(open : Int32, queued : Int32) : String
      parts = [] of String
      parts << "#{open} open review#{open == 1 ? "" : "s"}" if open > 0
      parts << "#{queued} instruction#{queued == 1 ? "" : "s"} queued" if queued > 0
      parts.empty? ? "no reviews yet" : parts.join(", ")
    end

    private def members(chosen : Agent?)
      Membership.where(organization_id: @organization.id.not_nil!).order(login: :asc).all.map do |member|
        {"login" => member.login, "selected" => chosen.try(&.supervisor_github_id) == member.github_user_id}
      end
    end

    private def checked?(chosen : Agent?, allowed : Array(AgentRepository), repository : Repository) : Bool
      return false unless chosen && !chosen.all_repositories
      allowed.any? { |row| row.agent_id == chosen.id && row.repository_id == repository.id }
    end

    private def detail(agent : Agent, scopes, base : String)
      token = @admin ? @token : nil
      shown = token || "$VINTAGE_TOKEN"
      {
        "shown"      => true,
        "name"       => agent.name,
        "active"     => agent.active?,
        "supervisor" => "@#{agent.supervisor_login}",
        "all"        => agent.all_repositories,
        "repos"      => agent.all_repositories ? "all repositories" : (scopes[agent.id.not_nil!]? || [] of String).join(", ").presence || "none",
        "token"      => token || "",
        "hint"       => agent.token_hint,
        "created_by" => agent.created_by,
        "created_at" => agent.created_at,
        "revoked_at" => agent.revoked_at,
        "seen_at"    => agent.last_seen_at,
        "online"     => agent.online?,
        "client"     => agent.client || "",
        "command"    => "claude mcp add --transport http vintage \\\n  #{Address.mcp} \\\n  --header \"Authorization: Bearer #{shown}\"",
        "config"     => config(shown),
        "action"     => "#{base}/#{agent.name}",
        "trust"      => trust(agent),
      }
    end

    # How far the agent is from the trust the policy offers, its last strikes, and whether the viewer may take
    # the trust away (owners and the agent's supervisor).
    private def trust(agent : Agent)
      id = agent.id.not_nil!
      record = Agents::Trust.of(id)
      offer = Agents::Trust.offer(@organization)
      after = offer.try(&.trust).try(&.after) || 0
      labels = Review.where(id: Agents::Trust.strikes(id).compact_map(&.review_id)).all.to_h { |review| {review.id.not_nil!, review} }
      {
        "offered"   => !offer.nil?,
        "rule"      => offer.try(&.name) || "",
        "earned"    => record.earned,
        "after"     => after,
        "trusted"   => !offer.nil? && record.trusted?(after),
        "approvals" => offer.try(&.trust).try(&.approvals) || 0,
        "strikes"   => Agents::Trust.strikes(id).map do |strike|
          review = strike.review_id.try { |rid| labels[rid]? }
          {
            "what" => strike.kind == AgentStrike::WITHDRAWN ? "Withdrawn by @#{strike.by_login}" : "#{review.try(&.label) || "A change"} #{STRIKES[strike.kind]? || strike.kind}",
            "href" => review ? "/#{@organization.slug}/reviews/#{review.number}" : "",
            "sha"  => strike.sha.try(&.[0, 7]) || "",
            "at"   => strike.created_at,
          }
        end,
        "can_withdraw" => agent.active? && (@admin || @viewer == agent.supervisor_github_id) && record.earned > 0,
      }
    end

    # The same connection as a `.mcp.json` entry, for clients configured by file.
    private def config(token : String) : String
      {"mcpServers" => {"vintage" => {"type" => "http", "url" => Address.mcp, "headers" => {"Authorization" => "Bearer #{token}"}}}}.to_pretty_json
    end
  end
end
