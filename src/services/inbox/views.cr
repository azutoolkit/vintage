module Vintage
  # The inbox's views: everything open, what the viewer can approve now, the viewer's own reviews with those of the
  # agents they supervise, and one for each thing a row can say that somebody has to act on (`Inbox::Pills`).
  module Inbox::Views
    EVERYTHING = ""
    NEEDS      = "needs"
    READY      = "ready"
    WORKING    = "working"
    BLOCKED    = "blocked"
    MINE       = "mine"
    ALL        = [NEEDS, READY, WORKING, BLOCKED, MINE, EVERYTHING]

    LABELS = {NEEDS => "Needs my review", READY => "Ready to land", WORKING => "Agent working", BLOCKED => "Blocked",
              MINE => "Mine", EVERYTHING => "All"}

    # The view a request asked for; anything unknown is everything.
    def self.pick(value : String) : String
      ALL.includes?(value) ? value : EVERYTHING
    end

    # The open reviews of one viewer sorted into the views, each keeping the order of the list.
    class Sorted
      getter rows : Array(Reviews::Listing::Row)
      getter pills : Hash(Int64, Pills::Pill)

      def initialize(@rows, standing : Hash(Int64, Policy::Status), user : User, access : Repositories::Access, organization : Organization)
        @needs = Views.needs(@rows, standing, user, access, organization)
        @mine = Views.mine(@rows, user, organization)
        @pills = Pills.for(@rows, standing, @needs.map(&.review.id.not_nil!).to_set)
      end

      def of(view : String) : Array(Reviews::Listing::Row)
        case view
        when NEEDS                   then @needs
        when MINE                    then @mine
        when READY, WORKING, BLOCKED then @rows.select { |row| @pills[row.review.id.not_nil!]?.try(&.kind) == view }
        else                              @rows
        end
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
