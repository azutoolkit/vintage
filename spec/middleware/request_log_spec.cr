require "../spec_helper"

# Every line written while a signed-out visitor asks for *path*, whoever wrote it.
private def lines_for(path : String) : Array(String)
  lines = [] of String
  Log.capture(level: Log::Severity::Trace) do |logs|
    Web.html(path)
    lines = logs.@entries.map { |entry| "#{entry.message} #{entry.data} #{entry.context} #{entry.exception.try(&.inspect_with_backtrace)}" }
  end
  lines
end

# The one access line for *path*, without its colours.
private def access_line(lines : Array(String), path : String) : String
  found = lines.map(&.gsub(/\e\[[\d;]*m/, "")).select(&.includes?("Path: #{path}"))
  found.size.should eq 1
  found.first
end

describe "The request log" do
  {"/auth/github/callback", "/setup/github/callback"}.each do |path|
    it "leaves the code and the state GitHub sends to #{path} out of the log" do
      lines = lines_for("#{path}?code=made-up-code&state=made-up-state")

      access_line(lines, path).should contain "GET Path: #{path} Endpoint: "
      lines.join('\n').should_not contain "made-up-code"
      lines.join('\n').should_not contain "made-up-state"
    end
  end

  it "leaves out the whole query string, whatever its parameters are called" do
    lines = lines_for("/login?anything=made-up-value&token=made-up-token")

    access_line(lines, "/login").should_not contain "?"
    lines.join('\n').should_not contain "made-up-"
  end

  it "logs the status the visitor got, also when there is no such page" do
    access_line(lines_for("/login"), "/login").should contain "Status: 200"
    access_line(lines_for("/auth/no/such/page?code=made-up-code"), "/auth/no/such/page").should contain "Status: 404"
  end
end
