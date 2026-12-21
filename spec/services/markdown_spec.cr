require "../spec_helper"

private def html(text : String) : String
  Vintage::Markdown.html(text)
end

describe Vintage::Markdown do
  it "draws what GitHub draws: headings, emphasis, lists, code, quotes and tables" do
    html("## What\n\nRemoves **the portal** and *its* ~~plans~~ `catalog/`.").should eq(
      "<h4>What</h4>\n<p>Removes <strong>the portal</strong> and <em>its</em> <del>plans</del> <code>catalog/</code>.</p>")
    html("# Top").should eq "<h3>Top</h3>"
    html("###### Deep").should eq "<h6>Deep</h6>"
    html("- one\n- two\n\n1. first").should contain "<ul>\n<li>one</li>\n<li>two</li>\n</ul>\n<ol>\n<li>first</li>\n</ol>"
    html("- [ ] todo\n- [x] done").should contain %(<li><input disabled="" type="checkbox"> todo</li>\n<li><input checked="" disabled="" type="checkbox"> done</li>)
    html("> said").should eq "<blockquote>\n<p>said</p>\n</blockquote>"
    html("```crystal\nputs \"<hi>\"\n```").should eq %(<pre><code class="language-crystal">puts &quot;&lt;hi&gt;&quot;\n</code></pre>)
    table = html("| a | b |\n|---|--:|\n| 1 | 2 |")
    table.should contain "<th>a</th>"
    table.should contain %(<td align="right">2</td>)
  end

  it "keeps the line breaks of the text, as a GitHub comment does" do
    html("first\nsecond").should eq "<p>first<br>\nsecond</p>"
  end

  it "links only to the web and to mail, and marks every link" do
    rel = %(rel="noopener noreferrer nofollow")
    html("[docs](https://azutoolkit.org/docs?a=1&b=2)").should eq %(<p><a href="https://azutoolkit.org/docs?a=1&amp;b=2" #{rel}>docs</a></p>)
    html("see https://azutoolkit.org/docs").should contain %(<a href="https://azutoolkit.org/docs" #{rel}>https://azutoolkit.org/docs</a>)
    html("[mail](mailto:a@b.co)").should contain %(href="mailto:a@b.co")

    ["javascript:alert(1)", "JaVaScRiPt:alert(1)", "data:text/html;base64,PHNjcmlwdD4=", "vbscript:x", "file:///etc/passwd",
     "/acme/settings", "//evil.example/x", "#top"].each do |target|
      drawn = html("[click](#{target})")
      drawn.should eq("<p>click</p>"), "#{target} became #{drawn}"
    end
    html(%([x](https://a.b/"onmouseover="alert(1)))).should_not contain %("onmouseover)
  end

  it "draws an image as a link, so opening a review loads nothing from elsewhere" do
    drawn = html("![the logo](https://example.com/logo.png) ![](https://example.com/pixel.gif)")
    drawn.should_not contain "<img"
    drawn.should contain %(<a href="https://example.com/logo.png" rel="noopener noreferrer nofollow">the logo</a>)
    drawn.should contain %(<a href="https://example.com/pixel.gif" rel="noopener noreferrer nofollow">image</a>)
    html("![x](javascript:alert(1))").should eq "<p>x</p>"
  end

  it "never passes raw HTML on" do
    drawn = html("<script>alert(1)</script>\n\nA <img src=x onerror=alert(1)> and <iframe src=\"https://evil.example\"></iframe>\n\n<details><summary>s</summary>d</details>")
    drawn.should_not match(/<(script|img|iframe|details|summary)/i)
    drawn.should contain "&lt;script&gt;alert(1)&lt;/script&gt;"
    drawn.should contain "&lt;img src=x onerror=alert(1)&gt;"
    html("kept <!-- a note to self --> text\n\n<!-- a template comment -->").should eq "<p>kept  text</p>"
    html("`<b>` and <b>bold</b>").should eq "<p><code>&lt;b&gt;</code> and &lt;b&gt;bold&lt;/b&gt;</p>"
  end

  it "draws nothing for nothing, and very long text as plain text" do
    html("  \n").should eq ""
    long = "**x** <i>" + "a" * Vintage::Markdown::LIMIT
    html(long).should start_with %(<p class="md-plain">**x** &lt;i&gt;aaa)
  end
end
