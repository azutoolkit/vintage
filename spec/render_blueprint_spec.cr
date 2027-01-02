require "./spec_helper"
require "yaml"

# The Blueprints are public and applied in other people's accounts: they must never carry a secret or open a datastore.
private def blueprint(path : String) : YAML::Any
  YAML.parse(File.read(File.join(__DIR__, "..", path)))
end

private def variables(document : YAML::Any) : Array(YAML::Any)
  document["services"].as_a.flat_map { |service| service["envVars"]?.try(&.as_a) || [] of YAML::Any }
end

private def stores(document : YAML::Any) : Array(YAML::Any)
  (document["databases"]?.try(&.as_a) || [] of YAML::Any) + document["services"].as_a.select { |service| service["type"].as_s == "keyvalue" }
end

describe "the Render Blueprints" do
  {"render.yaml", "deploy/render-joobqui.yaml"}.each do |path|
    it "#{path} holds no value for anything secret" do
      found = variables(blueprint(path))
      found.should_not be_empty
      found.each do |variable|
        name = variable["key"].as_s
        next unless name.matches?(/(SECRET|KEY|CODE|PASSWORD|TOKEN|_URL)\z/)
        variable["value"]?.should be_nil, "#{name} has a value in #{path}: use generateValue, sync: false or a reference"
      end
    end

    it "#{path} keeps its datastores on the private network" do
      stores(blueprint(path)).each { |store| store["ipAllowList"].as_a.should be_empty }
    end

    it "#{path} runs one small paid web service, which has SSH, with a free Key Value, no disk and no database" do
      document = blueprint(path)
      document["databases"]?.should be_nil
      document["services"].as_a.each do |service|
        web = service["type"].as_s == "web"
        service["plan"].as_s.should eq(web ? "0.5c-512mb" : "free")
        # A second one would have mirrors, or an admin account, of its own
        service["numInstances"].as_i.should eq 1 if web
        service["disk"]?.should be_nil
      end
    end

    it "#{path} asks for the database's address and stays within the connections of a free Key Value" do
      found = variables(blueprint(path))
      found.find! { |variable| variable["key"].as_s == "DATABASE_URL" }["sync"].as_bool.should be_false
      found.find! { |variable| variable["key"].as_s == "REDIS_POOL_SIZE" }["value"].as_s.to_i.should be <= 10
    end
  end

  it "generates every secret Vintage needs" do
    found = variables(blueprint("render.yaml"))
    %w[CSRF_SECRET SESSION_SECRET SPARK_SECRET SOCIAL_AUTH_SECRET VINTAGE_SECRETS_KEY VINTAGE_SETUP_CODE].each do |name|
      found.find! { |variable| variable["key"].as_s == name }["generateValue"].as_bool.should be_true
    end
  end

  it "runs web and worker in one container, as both must see the same mirrors" do
    web = blueprint("render.yaml")["services"].as_a.find! { |service| service["type"].as_s == "web" }
    web["dockerCommand"].as_s.should eq "./vintage-server all"
  end

  it "asks for the console's Redis address and never signs anyone up from outside" do
    found = variables(blueprint("deploy/render-joobqui.yaml"))
    found.find! { |variable| variable["key"].as_s == "REDIS_URL" }["sync"].as_bool.should be_false
    found.find! { |variable| variable["key"].as_s == "JOOBQUI_SIGNUP" }["value"].as_s.should eq "closed"
    found.find! { |variable| variable["key"].as_s == "JOOBQUI_SAMPLES" }["value"].as_s.should eq "off"
  end

  it "makes the console's first account at the start, without a shell, with a generated password" do
    document = blueprint("deploy/render-joobqui.yaml")
    command = document["services"][0]["dockerCommand"].as_s
    command.should start_with "/bin/sh -c ./joobqui migrate &&"
    command.should contain "./joobqui accounts:create admin@example.com admin;"
    command.should end_with "; exec ./joobqui"
    # Render hands quotes to the shell as they are, which then looks for a program of that whole name
    command.should_not match(/["']/)
    found = variables(document).find! { |variable| variable["key"].as_s == "JOOBQUI_ACCOUNT_PASSWORD" }
    found["generateValue"].as_bool.should be_true
  end

  it "tells the console it is behind a proxy, without which it refuses every join token" do
    found = variables(blueprint("deploy/render-joobqui.yaml"))
    found.find! { |variable| variable["key"].as_s == "JOOBQUI_CLIENT_IP_HEADER" }["value"].as_s.should_not be_empty
  end

  it "asks for the image under the name CI publishes it, and deploys that image" do
    root = File.join(__DIR__, "..")
    from = File.read_lines(File.join(root, "Dockerfile.render")).find!(&.starts_with?("FROM "))
    from.should eq "FROM ghcr.io/azutoolkit/vintage:sha-${RENDER_GIT_COMMIT}"
    File.read(File.join(root, ".github/workflows/ci.yml")).should contain "IMAGE: ghcr.io/azutoolkit/vintage:sha-${{ github.sha }}"
    web = blueprint("render.yaml")["services"].as_a.find! { |service| service["type"].as_s == "web" }
    web["dockerfilePath"].as_s.should eq "./Dockerfile.render"
  end
end
