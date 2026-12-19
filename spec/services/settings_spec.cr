require "../spec_helper"

describe Vintage::Settings do
  it "stores a value and reads it back, replacing an earlier one" do
    Vintage::Settings.get("github.slug").should be_nil
    Vintage::Settings.set("github.slug", "vintage-one")
    Vintage::Settings.set("github.slug", "vintage-two")

    Vintage::Settings.get("github.slug").should eq "vintage-two"
    Setting.where(key: "github.slug").count.should eq 1
  end

  it "seals a secret: the stored row does not contain it" do
    Vintage::Settings.set("github.private_key", "very-secret-pem", secret: true)

    stored = Setting.find_by!(key: "github.private_key")
    stored.sealed.should be_true
    stored.value.should_not contain "very-secret-pem"
    Vintage::Settings.get("github.private_key").should eq "very-secret-pem"
  end

  it "does not open a sealed value moved to another key" do
    Vintage::Settings.set("github.private_key", "very-secret-pem", secret: true)
    stored = Setting.find_by!(key: "github.private_key")
    VintageDB.exec_query { |c| c.exec("UPDATE settings SET key = $1 WHERE id = $2", "github.client_secret", stored.id) }

    expect_raises(Vintage::Secrets::Error) { Vintage::Settings.get("github.client_secret") }
  end
end
