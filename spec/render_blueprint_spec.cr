require "./spec_helper"
require "yaml"

# render.yaml is public and applied in other people's accounts: it must never carry a secret or open a datastore.
describe "render.yaml" do
  blueprint = YAML.parse(File.read(File.join(__DIR__, "..", "render.yaml")))
  services = blueprint["services"].as_a

  it "holds no value for anything secret" do
    variables = services.flat_map { |service| service["envVars"]?.try(&.as_a) || [] of YAML::Any }
    variables.should_not be_empty
    variables.each do |variable|
      name = variable["key"].as_s
      next unless name.matches?(/(SECRET|KEY|CODE|PASSWORD|TOKEN)\z/)
      variable["value"]?.should be_nil, "#{name} has a value in render.yaml: use generateValue or sync: false"
    end
    %w[CSRF_SECRET SESSION_SECRET SPARK_SECRET SOCIAL_AUTH_SECRET VINTAGE_SECRETS_KEY VINTAGE_SETUP_CODE].each do |name|
      variables.find! { |variable| variable["key"].as_s == name }["generateValue"].as_bool.should be_true
    end
  end

  it "keeps the database and the queue on the private network" do
    stores = blueprint["databases"].as_a + services.select { |service| service["type"].as_s == "keyvalue" }
    stores.size.should eq 2
    stores.each { |store| store["ipAllowList"].as_a.should be_empty }
  end

  it "runs web and worker in the one container that has the disk" do
    web = services.find! { |service| service["type"].as_s == "web" }
    web["dockerCommand"].as_s.should eq "./vintage all"
    web["disk"]["mountPath"].as_s.should eq "/data"
  end
end
