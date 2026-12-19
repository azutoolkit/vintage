module Vintage
  module Api
    struct ClaimInput
      include JSON::Serializable

      getter text : String = ""
      getter path : String? = nil
      getter line : Int32? = nil

      # In a form body a claim is its JSON text.
      def self.from_www_form(value : String) : self
        from_json(value)
      end

      def to_www_form(form : URI::Params::Builder, name : String) : Nil
        form.add(name, to_json)
      end
    end

    struct ProofInput
      include JSON::Serializable

      getter kind : String = ""
      getter tests : Array(String) = [] of String

      # In a form body the proof is its JSON text.
      def self.from_www_form(value : String) : self
        from_json(value)
      end

      def to_www_form(form : URI::Params::Builder, name : String) : Nil
        form.add(name, to_json)
      end
    end

    # A new review, or with `review` a new revision of one.
    struct SubmitRequest
      include Azu::Request

      getter repository : String = ""
      getter head : String = ""
      getter title : String = ""
      getter intent : String = ""
      getter why : String = ""
      getter base : String = ""
      getter claims : Array(ClaimInput) = [] of ClaimInput
      getter review : Int32? = nil
      getter answers : Array(Int64) = [] of Int64
      # Missing: the review keeps what it said about its proof. Null: no proof any more.
      @[JSON::Field(presence: true)]
      getter proof : ProofInput? = nil
      @[JSON::Field(ignore: true)]
      getter? proof_present : Bool = false

      validate repository, size: 0..200
      validate head, size: 0..255
      validate title, size: 0..400
      validate intent, max_bytes: 40_000
      validate why, max_bytes: 40_000
      validate base, size: 0..255
    end

    struct WorkRequest
      include Azu::Request

      # Seconds to wait for work when there is none, 0 to 50.
      getter wait : Int32 = 0

      validate wait, gte: 0, lte: 50
    end

    struct ProgressRequest
      include Azu::Request

      getter message : String = ""
      # True to give the task back as not done; the message is then the reason.
      getter failed : Bool = false

      validate message, size: 1..2000
    end

    struct ReplyRequest
      include Azu::Request

      getter body : String = ""
      # True when the reply is the whole answer to the instruction held in this thread.
      getter finish_task : Bool = false

      validate body, max_bytes: 40_000
    end
  end
end
