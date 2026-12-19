module Vintage
  module Policy
    # A policy an owner tried to save that had problems, kept for a while so the page can show it again with
    # what is wrong. Too large for the session cookie.
    module Draft
      KEEP = 30.minutes

      def self.get(organization : Organization, user : User) : String?
        Azu.cache.get(key(organization, user))
      end

      def self.keep(organization : Organization, user : User, text : String) : Nil
        Azu.cache.set(key(organization, user), text, KEEP)
      end

      def self.clear(organization : Organization, user : User) : Nil
        Azu.cache.delete(key(organization, user))
      end

      private def self.key(organization : Organization, user : User) : String
        "vintage:policy-draft:#{organization.id}:#{user.id}"
      end
    end
  end
end
