# What a listed person may run in a deployed Vintage, from the development dashboard in edit mode (`azu connect vintage --edit`), and
# anybody with a shell there. Both do what the worker does by itself, now and in this process; both are safe to repeat.
module Vintage
  task "github:poll", "Asks GitHub now what a webhook would have told", remote: true do |task|
    news = GitHub::Poll.run
    task.puts "#{news} #{news == 1 ? "repository" : "repositories"} had news. With none, another process may be asking just now."
  end

  task "landing:sweep", "Looks at every landing queue now, as the worker does every 20 seconds", remote: true do |task|
    next task.puts Landing::Hold::SENTENCE if Landing::Hold.on?

    stepped = Landing::Orchestrator.sweep
    task.puts "Looked at #{stepped} landing #{stepped == 1 ? "queue" : "queues"}. One that another process is working on is left to it."
  end
end
