require "markd"

module Vintage
  # Text that people and agents write (a review's description, a comment), drawn as GitHub draws Markdown.
  #
  # The text comes from outside, so the output is built here and nowhere else: raw HTML in it is shown as
  # text, a link goes only to the web or to a mail address, and an image is a link (opening a review loads
  # nothing from another site). It is the one thing a template prints with `| safe` that an author wrote.
  module Markdown
    # Longer text is drawn as plain text: nothing that long is a description.
    LIMIT   = 60_000
    LINK    = /\A(?:https?:\/\/|mailto:)[^\s<>"]+\z/i
    REL     = "noopener noreferrer nofollow"
    OPTIONS = Markd::Options.new(safe: true, gfm: true, autolink: true)

    def self.html(text : String) : String
      text = text.strip
      return "" if text.empty?
      return plain(text) if text.size > LIMIT
      Renderer.new(OPTIONS).render(Markd::Parser.parse(text, OPTIONS), nil).strip
    rescue ex : Exception
      # A parser fault must not take the page down: the text is still readable as it was written.
      Log.warn { "Markdown was drawn as plain text: #{ex.class}" }
      plain(text)
    end

    def self.plain(text : String) : String
      %(<p class="md-plain">#{HTML.escape(text)}</p>)
    end

    def self.link?(destination : String) : Bool
      destination.matches?(LINK)
    end

    class Renderer < Markd::HTMLRenderer
      @links = [] of Bool

      # A description never competes with the page's own headings: `#` is drawn as a third-level heading.
      def heading(node : Markd::Node, entering : Bool) : Nil
        name = "h#{(node.data["level"].as(Int32) + 2).clamp(3, 6)}"
        if entering
          newline
          tag(name)
        else
          tag(name, end_tag: true)
          newline
        end
      end

      def link(node : Markd::Node, entering : Bool) : Nil
        anchor(node.data["destination"].as(String), entering)
      end

      # An image is a link with its alternative text: nothing is fetched from another site.
      def image(node : Markd::Node, entering : Bool) : Nil
        anchor(node.data["destination"].as(String), entering)
        output("image") if entering && node.first_child?.nil?
      end

      # As in a GitHub comment or pull request, a line break in the text is a line break on the page.
      def soft_break(node : Markd::Node, entering : Bool) : Nil
        tag("br")
        newline
      end

      # Raw HTML is never passed on. A comment says nothing to a reader; anything else is shown as written.
      def html_block(node : Markd::Node, entering : Bool) : Nil
        return if comment?(node.text)
        newline
        tag("p")
        output(node.text)
        tag("p", end_tag: true)
        newline
      end

      def html_inline(node : Markd::Node, entering : Bool) : Nil
        output(node.text) unless comment?(node.text)
      end

      private def anchor(destination : String, entering : Bool) : Nil
        unless entering
          tag("a", end_tag: true) if @links.pop?
          return
        end
        allowed = Markdown.link?(destination)
        @links << allowed
        tag("a", {"href" => escape(destination), "rel" => REL}) if allowed
      end

      private def comment?(text : String) : Bool
        text.strip.starts_with?("<!--")
      end
    end
  end
end
