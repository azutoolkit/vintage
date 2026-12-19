module Vintage
  module Api
    # An error of the agent API. Always JSON, whatever the caller says it accepts: `{"error": {"code", "message"}}`.
    class Error < Azu::Response::Error
      def initialize(http_status : Int32, code : String, message : String)
        status = HTTP::Status.new(http_status)
        super(status.description || "Error", status, [] of String, nil, nil, code: code, detail: message)
      end

      def to_s(context : HTTP::Server::Context)
        context.response.status_code = status_code
        context.response.content_type = "application/json"
        context.response.headers["Cache-Control"] = "no-store"
        context.response.print({error: {code: code, message: detail}}.to_json)
      end

      # The framework lists what failed as texts, or by field for a request that broke its own rules.
      private def self.reasons(errors : JSON::Any?) : Array(String)
        if by_field = errors.try(&.as_h?)
          by_field.flat_map { |field, said| (said.as_a? || [] of JSON::Any).compact_map(&.as_s?).map { |text| "#{field} #{text}" } }
        else
          errors.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String
        end
      end

      CODES = {
        400 => "bad_request", 404 => "not_found", 405 => "method_not_allowed", 413 => "too_large",
        415 => "unsupported_media_type", 422 => "invalid", 429 => "too_many_requests",
      }

      # The code and message for an error the framework answered itself, read from its problem body. What went
      # wrong with the request is passed on; what went wrong inside Vintage stays in the log.
      def self.wording(status : Int32, body : String) : {String, String}
        return {"internal_error", "Vintage could not answer. The error is in its log."} if status >= 500
        code = CODES[status]? || "error"
        return {code, "There is no such address in this API. It is described at /api/v1/openapi.json."} if status == 404
        problem = JSON.parse(body).as_h? rescue nil
        detail = problem.try(&.["detail"]?).try(&.as_s?).to_s
        reasons = reasons(problem.try(&.["errors"]?))
        field = detail.match(/#(\w+) at line/).try(&.[1])
        said = reasons.empty? ? detail.lines.first?.to_s.strip : reasons.join(", ")
        said = "#{field}: #{said}" if field && reasons.empty?
        said = HTTP::Status.new(status).description.to_s if said.empty?
        {code, status == 400 ? "The request could not be read. #{said}" : said}
      end
    end
  end
end
