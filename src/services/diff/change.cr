require "json"

module Vintage
  # A change between two commits, as data: files, their hunks and numbered lines.
  module Diff
    enum Kind
      Context
      Add
      Del
      # Git's "\ No newline at end of file", about the line before it.
      NoNewline

      def sign : String
        case self
        in Context   then " "
        in Add       then "+"
        in Del       then "-"
        in NoNewline then "\\"
        end
      end

      def self.from_sign(sign : String) : Kind
        case sign
        when "+"  then Add
        when "-"  then Del
        when "\\" then NoNewline
        else           Context
        end
      end
    end

    # `old_no` and `new_no` are the line's numbers before and after the change (nil on the side it is not on).
    record Line, kind : Kind, text : String, old_no : Int32?, new_no : Int32?

    # `tags` is what the classifier found in the hunk (`Vintage::Semantic::Tag`), empty until it has run.
    record Hunk, old_start : Int32, old_count : Int32, new_start : Int32, new_count : Int32, section : String,
      lines : Array(Line), tags : Array(String) = [] of String do
      def additions : Int32
        lines.count(&.kind.add?)
      end

      def deletions : Int32
        lines.count(&.kind.del?)
      end

      # Stored compactly: line numbers are recomputed from the hunk's start when it is read back.
      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "os", old_start
          json.field "oc", old_count
          json.field "ns", new_start
          json.field "nc", new_count
          json.field "s", section
          json.field "t", tags unless tags.empty?
          json.field "l" do
            json.array do
              lines.each do |line|
                json.array do
                  json.string line.kind.sign
                  json.string line.text
                end
              end
            end
          end
        end
      end

      def self.from_json(value : JSON::Any) : Hunk
        old_start = value["os"].as_i
        new_start = value["ns"].as_i
        signed = value["l"].as_a.map { |entry| {Kind.from_sign(entry[0].as_s), entry[1].as_s} }
        tags = value["t"]?.try(&.as_a?).try(&.map(&.as_s)) || [] of String
        new(old_start, value["oc"].as_i, new_start, value["nc"].as_i, value["s"].as_s,
          Hunk.number(signed, old_start, new_start), tags)
      end

      def self.number(signed : Array({Kind, String}), old_start : Int32, new_start : Int32) : Array(Line)
        old_no = old_start
        new_no = new_start
        signed.map do |kind, text|
          case kind
          in .context?
            line = Line.new(kind, text, old_no, new_no)
            old_no += 1
            new_no += 1
          in .add?
            line = Line.new(kind, text, nil, new_no)
            new_no += 1
          in .del?
            line = Line.new(kind, text, old_no, nil)
            old_no += 1
          in .no_newline?
            line = Line.new(kind, text, nil, nil)
          end
          line
        end
      end
    end

    module Change
      ADDED    = "added"
      MODIFIED = "modified"
      DELETED  = "deleted"
      RENAMED  = "renamed"
      COPIED   = "copied"
      RETYPED  = "retyped"

      # Git's one-letter status.
      def self.from_status(letter : Char) : String
        case letter
        when 'A' then ADDED
        when 'D' then DELETED
        when 'R' then RENAMED
        when 'C' then COPIED
        when 'T' then RETYPED
        else          MODIFIED
        end
      end
    end

    # One changed file. `hunks` is empty for a binary file, a pure rename or mode change, and for a file whose
    # diff is too large to keep (`too_large`).
    record FileChange, path : String, old_path : String?, change : String, additions : Int32, deletions : Int32,
      binary : Bool, too_large : Bool, hunks : Array(Hunk) do
      def self.hunks_json(hunks : Array(Hunk)) : JSON::Any
        JSON.parse(hunks.to_json)
      end

      def self.hunks_from(value : JSON::Any?) : Array(Hunk)
        return [] of Hunk unless list = value.try(&.as_a?)
        list.map { |hunk| Hunk.from_json(hunk) }
      end
    end
  end
end
