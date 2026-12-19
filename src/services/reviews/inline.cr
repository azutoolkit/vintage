module Vintage
  module Reviews
    # What changed inside a line: the part of a removed line and of the line that replaced it that differ,
    # found by what the two share at their start and end.
    module Inline
      # Lines that share less than this, indentation aside, are two different lines: nothing is marked.
      # Nothing is marked either when more than two thirds of both lines differ.
      SHARED = 3

      # The byte ranges that differ in `old` and in `new`, nil when the lines have too little in common.
      # A range can be empty: text was only added, or only taken away.
      def self.between(old : Bytes, new : Bytes) : {Range(Int32, Int32), Range(Int32, Int32)}?
        shortest = {old.size, new.size}.min
        head = 0
        while head < shortest && old[head] == new[head]
          head += 1
        end
        tail = 0
        while tail < shortest - head && old[old.size - 1 - tail] == new[new.size - 1 - tail]
          tail += 1
        end
        head = whole_word_before(old, new, head)
        tail = whole_word_after(old, new, tail)
        indent = indentation(old, head)
        return nil if head - indent + tail < SHARED
        return nil if mostly?(old.size - head - tail, old.size - indent) && mostly?(new.size - head - tail, new.size - indent)
        {head...(old.size - tail), head...(new.size - tail)}
      end

      # Moves the start of the difference back to the start of the word it falls in, so `current` against
      # `by_kid` is marked whole and not from its second letter. Also keeps a UTF-8 character in one piece.
      private def self.whole_word_before(old : Bytes, new : Bytes, head : Int32) : Int32
        while head > 0 && Syntax.word?(old[head - 1]) && (word_at?(old, head) || word_at?(new, head))
          head -= 1
        end
        head
      end

      private def self.whole_word_after(old : Bytes, new : Bytes, tail : Int32) : Int32
        while tail > 0 && Syntax.word?(old[old.size - tail]) &&
              (word_at?(old, old.size - tail - 1) || word_at?(new, new.size - tail - 1))
          tail -= 1
        end
        tail
      end

      # Whether `changed` bytes are most of a line of `size`: then the mark would say little.
      private def self.mostly?(changed : Int32, size : Int32) : Bool
        changed * 3 > size * 2
      end

      private def self.word_at?(bytes : Bytes, index : Int32) : Bool
        0 <= index < bytes.size && Syntax.word?(bytes[index])
      end

      private def self.indentation(bytes : Bytes, upto : Int32) : Int32
        count = 0
        while count < upto && (bytes[count] === ' ' || bytes[count] === '\t')
          count += 1
        end
        count
      end
    end
  end
end
