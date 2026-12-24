# Seed: demo_ci (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Sixty days of CI on the demo repositories, for the charts on the Insights page: quiet weekends, a slower and
# less reliable first month, one flaky check, and a default branch that broke a few times.
# The same rows every time; safe to run again.
require "../../../vintage"

module DemoCI
  DAYS = 60

  def self.run : Nil
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_ci: run demo_organization first")
    repositories = Repository.where(organization_id: organization.id.not_nil!).order(id: :asc).all
    return puts("Seed demo_ci: already there") if CheckRun.where(repository_id: repositories.map(&.id.not_nil!)).count > 0
    random = Random.new(7)
    today = Time.utc.at_beginning_of_day
    id = 0_i64
    repositories.each do |repository|
      (0...DAYS).reverse_each do |back|
        day = today - back.days
        next if day.saturday? || day.sunday?
        early = back >= 30
        random.rand(1..4).times do |push|
          start = day + 8.hours + (push * 150 + random.rand(60)).minutes
          sha = Digest::SHA1.hexdigest("#{repository.name}-#{back}-#{push}")
          branch = push.even? ? repository.default_branch : "vintage/landing/#{back}#{push}"
          {"build" => 4, "lint" => 1, "integration" => early ? 14 : 9}.each do |name, minutes|
            roll = random.rand
            failed = roll < (name == "integration" ? (early ? 0.16 : 0.09) : 0.03)
            took = minutes.minutes + random.rand(minutes * 40).seconds
            again = failed && name == "integration" && random.rand < 0.4
            id = keep(repository, id, sha, branch, name, failed, start, took)
            id = keep(repository, id, sha, branch, name, false, start + took + 6.minutes, took) if again
          end
        end
      end
    end
    puts "Seed demo_ci: #{id} check runs"
  end

  private def self.keep(repository, id : Int64, sha : String, branch : String, name : String, failed : Bool, start : Time, took : Time::Span) : Int64
    return id if start + took > Time.utc
    run = Vintage::GitHub::FinishedRun.new(id + 1, 1_i64, name, failed ? "failure" : "success", start, start + took)
    Vintage::Insights::CheckRuns.keep(repository, sha, branch, run)
    id + 1
  end
end

DemoCI.run
