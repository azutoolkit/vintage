module Vintage
  # The inbox's three views: everything open, what the viewer can approve now, and the viewer's own reviews with
  # those of the agents they supervise.
  module Inbox::Views
    EVERYTHING = ""
    NEEDS      = "needs"
    MINE       = "mine"
    ALL        = [NEEDS, MINE, EVERYTHING]

    LABELS = {NEEDS => "Needs me", MINE => "Mine and my agents", EVERYTHING => "Everything"}

    # The view a request asked for; anything unknown is everything.
    def self.pick(value : String) : String
      ALL.includes?(value) ? value : EVERYTHING
    end

    def self.select(view : String, rows : Array(Reviews::Listing::Row), standing : Hash(Int64, Policy::Status),
                    user : User, access : Repositories::Access, organization : Organization) : Array(Reviews::Listing::Row)
      case view
      when NEEDS then needs(rows, standing, user, access, organization)
      when MINE  then mine(rows, user, organization)
      else            rows
      end
    end

    # Reviews still waiting for an approval the viewer may give and that would count.
    def self.needs(rows, standing, user, access, organization) : Array(Reviews::Listing::Row)
      return [] of Reviews::Listing::Row unless github_id = user.github_id
      teams = Policy::Teams.for(organization)
      visibility = Repositories::Visibility.for(organization, user)
      rows.select do |row|
        next false unless (target = row.target) && (status = standing[target.id.not_nil!]?)
        next false if status.satisfied? || status.approved_by?(github_id)
        next false if Reviews::Approve.refusal(row.review, row.repository, target, user, access.write?(row.repository), visibility)
        status.open.any? { |line| line.need.team.nil? || teams.member?(line.need.team.not_nil!, github_id) }
      end
    end

    def self.mine(rows, user, organization) : Array(Reviews::Listing::Row)
      agents = supervised(user, organization)
      rows.select do |row|
        review = row.review
        review.author_user_id == user.id || (review.agent_id.try { |id| agents.includes?(id) } || false)
      end
    end

    private def self.supervised(user : User, organization : Organization) : Set(Int64)
      return Set(Int64).new unless github_id = user.github_id
      Agent.where(organization_id: organization.id.not_nil!, supervisor_github_id: github_id).all.compact_map(&.id).to_set
    end
  end
end
