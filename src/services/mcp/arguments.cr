module Vintage
  module Mcp
    # The arguments of one tool call, read with the types the tool declares. What is wrong with them is said
    # in words the calling model can act on (`Agents::Refused`).
    struct Arguments
      def initialize(@values : Hash(String, JSON::Any), @known : Set(String))
        unknown = @values.keys.reject { |key| @known.includes?(key) }
        raise Agents::Refused.new("Unknown argument#{unknown.size == 1 ? "" : "s"}: #{unknown.join(", ")}. This tool takes: #{@known.join(", ")}.") unless unknown.empty?
      end

      def string(name : String) : String
        value = @values[name]? || return ""
        return "" if value.raw.nil?
        value.as_s? || raise Agents::Refused.new("`#{name}` must be a string")
      end

      def string!(name : String) : String
        string(name).presence || raise Agents::Refused.new("`#{name}` is required")
      end

      def integer(name : String) : Int64?
        value = @values[name]? || return nil
        return nil if value.raw.nil?
        value.as_i64? || raise Agents::Refused.new("`#{name}` must be a whole number")
      end

      def integer!(name : String) : Int64
        integer(name) || raise Agents::Refused.new("`#{name}` is required")
      end

      # A review number: "V-12" is accepted for 12, since that is how reviews are written everywhere.
      def number(name : String) : Int32?
        value = @values[name]? || return nil
        return nil if value.raw.nil?
        number = value.as_i64? || value.as_s?.try(&.lchop("V-").lchop("v-").to_i64?)
        raise Agents::Refused.new("`#{name}` must be a review number, such as 12") unless number && number > 0 && number < Int32::MAX
        number.to_i
      end

      def number!(name : String) : Int32
        number(name) || raise Agents::Refused.new("`#{name}` is required")
      end

      def bool(name : String) : Bool
        value = @values[name]? || return false
        return false if value.raw.nil?
        flag = value.as_bool?
        raise Agents::Refused.new("`#{name}` must be true or false") if flag.nil?
        flag
      end

      def integers(name : String) : Array(Int64)
        value = @values[name]? || return [] of Int64
        return [] of Int64 if value.raw.nil?
        list = value.as_a? || raise Agents::Refused.new("`#{name}` must be a list of numbers")
        list.map { |item| item.as_i64? || raise Agents::Refused.new("`#{name}` must be a list of numbers") }
      end

      def claims(name : String) : Array(Reviews::Claims::Input)
        value = @values[name]? || return [] of Reviews::Claims::Input
        return [] of Reviews::Claims::Input if value.raw.nil?
        list = value.as_a? || raise Agents::Refused.new("`#{name}` must be a list")
        raise Agents::Refused.new("Give at most #{Reviews::Claims::MAX} claims") if list.size > Reviews::Claims::MAX
        list.map do |item|
          fields = item.as_h? || raise Agents::Refused.new("Each claim is an object with `text`, and optionally `path` and `line`")
          text = fields["text"]?.try(&.as_s?).try(&.strip).presence || raise Agents::Refused.new("Each claim needs `text`")
          path = fields["path"]?.try(&.as_s?).try(&.strip).presence
          line = fields["line"]?.try(&.as_i64?)
          raise Agents::Refused.new("A claim's `line` needs its `path`") if line && !path
          raise Agents::Refused.new("A claim's `line` must be a positive line number") if line && (line < 1 || line > 9_999_999)
          Reviews::Claims::Input.new(text, path, line.try(&.to_i))
        end
      end
    end
  end
end
