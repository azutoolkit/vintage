module Vintage
  # GitHub's webhook deliveries. The body is read as sent: the signature is over its exact bytes.
  struct Webhooks::GithubEndpoint
    include Azu::Endpoint(Azu::Request, Azu::Response::Empty)

    post "/webhooks/github"

    def call : Azu::Response::Empty
      unless body = read_body
        status 413
        return Azu::Response::Empty.new
      end

      outcome = Webhooks::Receive.call(body, header["X-Hub-Signature-256"]?, header["X-GitHub-Delivery"]?,
        header["X-GitHub-Event"]?)
      status code_for(outcome)
      Azu::Response::Empty.new
    end

    # nil when the body is larger than a delivery can be.
    private def read_body : String?
      limit = Webhooks::Receive::MAX_BYTES
      declared = header["Content-Length"]?.try(&.to_i64?)
      return if declared && declared > limit
      return "" unless io = context.request.body
      body = IO::Sized.new(io, limit + 1).gets_to_end
      body.bytesize > limit ? nil : body
    end

    private def code_for(outcome : Webhooks::Receive::Outcome) : Int32
      case outcome
      in .accepted?       then 202
      in .duplicate?      then 200
      in .bad_signature?  then 401
      in .not_configured? then 503
      in .malformed?      then 400
      end
    end
  end
end
