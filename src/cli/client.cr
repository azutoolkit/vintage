require "http/client"
require "uri"
require "../version"

module Vintage
  module Cli
    # What the server said: the status, the JSON body as text, and `Retry-After` when it sent one.
    record Answer, status : Int32, body : String, retry_after : String? = nil

    # How a request reaches a Vintage server. The specs hand requests to the app in process.
    abstract class Transport
      abstract def call(method : String, path : String, body : String?, patience : Time::Span) : Answer
    end

    # HTTPS with the certificate checked (the standard library's default; there is no way to turn it off here).
    class Http < Transport
      def initialize(@base : URI, @token : String)
      end

      def call(method : String, path : String, body : String?, patience : Time::Span) : Answer
        client = HTTP::Client.new(@base)
        client.connect_timeout = 10.seconds
        client.read_timeout = patience
        headers = HTTP::Headers{
          "Authorization" => "Bearer #{@token}",
          "Accept"        => "application/json",
          "User-Agent"    => "vintage-cli/#{Vintage::VERSION}",
        }
        headers["Content-Type"] = "application/json" if body
        response = client.exec(method, "#{@base.path.rstrip('/')}/api/v1#{path}", headers, body)
        Answer.new(response.status_code, response.body, response.headers["Retry-After"]?)
      ensure
        client.try(&.close)
      end
    end

    # Where the server is. Plain HTTP carries the token in clear text, so it is taken only for this machine
    # unless the caller says otherwise.
    module Address
      LOCAL = {"localhost", "127.0.0.1", "::1", "[::1]"}

      def self.problem(text : String, allow_http : Bool) : String?
        uri = URI.parse(text)
        host = uri.host
        return "#{text.inspect} is not an address: give it as https://vintage.example.com" if host.nil? || host.empty?
        case uri.scheme
        when "https" then nil
        when "http"
          return nil if allow_http || LOCAL.includes?(host)
          "#{text} is plain HTTP: the token would travel unprotected. Use https, or pass --insecure-http."
        else "#{text.inspect} is not an address: give it as https://vintage.example.com"
        end
      rescue URI::Error
        "#{text.inspect} is not an address: give it as https://vintage.example.com"
      end
    end
  end
end
