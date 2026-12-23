module Vintage
  # One line per request, as `Azu::Handler::Logger` writes it, but never the query string. Azu hides a parameter by
  # its name (`token`, `api_key`), and the names of the one-time values GitHub sends to `/auth/github/callback` and
  # `/setup/github/callback` (`code`, `state`) are not on its list, which cannot be changed.
  class RequestLog
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      started = Time.instant
      begin
        call_next(context)
      ensure
        elapsed = Time.instant - started
        Azu.current_config.log.info { line(context, elapsed) }
      end
    end

    private def line(context : HTTP::Server::Context, elapsed : Time::Span) : String
      request = context.request
      status = context.response.status_code

      String.build do |io|
        io << address(request).colorize(:green).underline << " ⤑ "
        io << Azu::LogText.safe(request.method, Azu::LogText::REASON_LENGTH).colorize(:yellow)
        io << " Path: " << path(request).colorize(:light_blue)
        io << " Endpoint: " << (context.azu_endpoint || "unknown").colorize(:magenta)
        io << " Status: " << status.colorize(colour(status))
        io << " Latency: " << "#{elapsed.total_milliseconds.round(2)}ms".colorize(:green)
      end
    end

    # What the client asked for up to the first `?`, with the characters that could forge a log line made visible.
    private def path(request : HTTP::Request) : String
      Azu::LogText.target(request.resource.partition('?').first)
    end

    private def address(request : HTTP::Request) : String
      case address = request.remote_address
      when Nil               then "-"
      when Socket::IPAddress then address.address
      else                        address.to_s
      end
    end

    private def colour(status : Int32) : Symbol
      case status
      when 200..299 then :green
      when 300..399 then :blue
      when 400..499 then :yellow
      when 500..599 then :red
      else               :white
      end
    end
  end
end
