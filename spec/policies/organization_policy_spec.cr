require "../spec_helper"

private def principal(user : User) : Azu::Auth::Identity
  Azu::Auth::Identity.new(user.id.to_s, user.handle, auth_scheme: :cookie, social_uid: user.github_id.try(&.to_s))
end

describe Vintage::OrganizationPolicy do
  it "lets a member see the organization and only an owner administer it" do
    owner = Fixtures.user("dkim")
    member = Fixtures.user("mchen")
    stranger = Fixtures.user("eve")
    acme = Fixtures.organization("acme", members: [member], admins: [owner])

    Vintage::OrganizationPolicy.new(principal(owner), acme).show?.should be_true
    Vintage::OrganizationPolicy.new(principal(owner), acme).admin?.should be_true
    Vintage::OrganizationPolicy.new(principal(member), acme).show?.should be_true
    Vintage::OrganizationPolicy.new(principal(member), acme).admin?.should be_false
    Vintage::OrganizationPolicy.new(principal(stranger), acme).show?.should be_false
    Vintage::OrganizationPolicy.new(principal(stranger), acme).admin?.should be_false
  end

  it "shows nothing to an account without a GitHub identity, or once the app is removed" do
    owner = Fixtures.user("dkim")
    acme = Fixtures.organization("acme", admins: [owner])

    Vintage::OrganizationPolicy.new(principal(Fixtures.local_user), acme).show?.should be_false

    acme.state = Organization::REMOVED
    acme.save!
    Vintage::OrganizationPolicy.new(principal(owner), acme).show?.should be_false
    Vintage::OrganizationPolicy.new(principal(owner), acme).admin?.should be_false
  end
end
