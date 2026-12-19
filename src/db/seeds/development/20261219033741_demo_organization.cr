# Seed: demo_organization (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Two organizations with repositories and members, and a local account that belongs to both, so the pages
# below /:org can be opened without a GitHub App. Nothing here talks to GitHub: "Sync now" has no
# installation to read from. Safe to run again: existing rows are kept.
require "crypto/bcrypt/password"
require "../../../models/**"

module DemoOrganization
  # GitHub ids far above anything real, so a later real sync never collides with them.
  BASE  = 9_000_000_000_i64
  EMAIL = "dev@vintage.test"

  ORGANIZATIONS = {
    "acme"      => %w[platform billing web infra docs mobile-app design-tokens],
    "acme-labs" => %w[prototypes research-notes],
  }
  MEMBERS = %w[dev mchen dkim priya jonas]

  def self.run : Nil
    password = account
    ORGANIZATIONS.each_with_index do |(login, repositories), index|
      organization = Organization.find_by(github_id: BASE + index) ||
                     Organization.new(BASE + index, login, Organization.slug_for(login))
      organization.synced_at ||= Time.utc
      organization.save!
      id = organization.id.not_nil!

      repositories.each_with_index do |name, position|
        github_id = BASE + 1000 * (index + 1) + position
        next if Repository.exists?(github_id: github_id)
        repository = Repository.new(id, github_id, name, "#{login}/#{name}")
        repository.visibility = "public" if name == "docs"
        repository.default_branch = "develop" if name == "mobile-app"
        repository.save!
      end

      MEMBERS.each_with_index do |member, position|
        next if Membership.exists?(organization_id: id, github_user_id: BASE + 100 + position)
        Membership.new(id, BASE + 100 + position, member, position == 0 ? Membership::ADMIN : Membership::MEMBER).save!
      end
    end

    puts "Seed demo_organization: sign in at /login as #{EMAIL}"
    puts "  password (shown once, this database only): #{password}" if password
  end

  # The local account that is "dev" in both organizations. Returns its password when it was created just now.
  private def self.account : String?
    password = nil
    user = User.find_by(email: EMAIL)
    unless user
      password = ENV["SEED_PASSWORD"]?.presence || Random::Secure.urlsafe_base64(12)
      user = User.new(EMAIL, Crypto::Bcrypt::Password.create(password).to_s)
    end
    user.github_id = BASE + 100
    user.login = "dev"
    user.name = "Dev Account"
    user.save!
    password
  end
end

DemoOrganization.run
