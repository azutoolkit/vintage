# Seed: demo_policy (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Teams, a default policy and a few approvals for the demo organization, so the review page and the inbox
# show what a policy asks and who has given it. Safe to run again.
require "../../../vintage"

module DemoPolicy
  TEAMS = {
    "sec-team"      => %w[mchen priya],
    "api-owners"    => %w[jonas dkim],
    "data-platform" => %w[dkim dev],
  }

  POLICY = <<-YAML
    # One approval from a member with write access, unless a rule below asks for more.
    default:
      approvals: 1

    rules:
      - name: auth-logic
        when:
          paths: ["**/auth/**"]
          tags: [security_sensitive, internal_logic]
        require:
          team: sec-team
          approvals: 1

      - name: public-api
        when:
          tags: [public_api_change]
        require:
          team: api-owners
          approvals: 1

      - name: sql-migrations
        when:
          paths: ["db/migrations/**"]
        require:
          team: data-platform
          approvals: 1

    YAML

  # Review title (start) => who approved its latest revision.
  APPROVALS = {
    "Pin JWT verification"        => %w[jonas],
    "Raise the gateway's request" => %w[mchen],
  }

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_policy: run demo_organization first")
    id = organization.id.not_nil!
    members = Membership.where(organization_id: id).all.to_h { |member| {member.login, member} }

    TEAMS.each_with_index do |(slug, logins), index|
      team = Team.find_by(organization_id: id, slug: slug) || Team.new(id, organization.github_id * 100 + index + 1, slug, slug)
      team.save!
      logins.each do |login|
        next unless member = members[login]?
        next if TeamMember.exists?(team_id: team.id.not_nil!, github_user_id: member.github_user_id)
        TeamMember.new(team.id.not_nil!, member.github_user_id, login).save!
      end
    end

    Organization.where(id: id).update_all(policy: POLICY) if organization.policy.nil?

    APPROVALS.each do |title, logins|
      review = Review.where(organization_id: id).all.find(&.title.starts_with?(title)) || next
      revision = Revision.where(review_id: review.id.not_nil!, state: Revision::READY).order(number: :desc).first || next
      logins.each do |login|
        next unless member = members[login]?
        next if Approval.exists?(revision_id: revision.id.not_nil!, github_user_id: member.github_user_id)
        Approval.new(review.id.not_nil!, revision.id.not_nil!, member.github_user_id, login).save!
      end
    end
    puts "Seed demo_policy: #{TEAMS.size} teams, a default policy and approvals for acme"
  end
end

DemoPolicy.run
