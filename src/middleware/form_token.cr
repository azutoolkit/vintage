module Vintage
  # The CSRF field of a page.
  #
  # Azu signs a new token, and replaces the visitor's CSRF cookie, every time a page asks for the field. A page
  # that is already open then holds a token the cookie no longer matches, and its forms are refused: after the
  # page refreshed its live parts, or after the same person opened a second tab. So a page keeps the token the
  # visitor already holds while Azu itself would still accept it and it has more than half its life left, and
  # lets Azu sign a new one otherwise. Templates print the field with `{{ csrf_tag | safe }}`, which asks Azu for
  # the token of this response: the one kept here.
  module FormToken
    def self.tag(context : HTTP::Server::Context) : String
      csrf = Azu::Handler::CSRF.default
      csrf.keep_token(context)
      csrf.tag(context)
    end
  end
end

# Reopened only to ask the handler what it already answers when it validates a request ("is this cookie a token
# you signed, and is it still good?") and to send that same token again. What it accepts does not change.
class Azu::Handler::CSRF
  def keep_token(context : HTTP::Server::Context) : Nil
    return unless @strategy.signed_double_submit?
    return if context.response.cookies[@cookie_name]?
    token = cookie_token(context) || return
    return unless verify_hmac_token(token)
    issued = token.split(":")[1].to_i64? || return
    set_token_cookie(context, token) if Azu::Clock.now.to_unix - issued < @cookie_max_age // 2
  end
end
