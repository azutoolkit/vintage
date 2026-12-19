module Vintage
  # What `app_layout.jinja` draws on every signed-in page: the viewer, the organization switcher and the section
  # that is current. Pages add their own values with `Shell.with`.
  module Shell
    alias Data = Hash(String, Crinja::Value)

    def self.data(user : User?, csrf_tag : String, organization : Organization? = nil, section : String = "",
                  inbox_count : Int32 = 0) : Data
      data = Data.new
      data["csrf_tag"] = Crinja::Value.new(csrf_tag)
      data["section"] = Crinja::Value.new(section)
      data["inbox_count"] = Crinja::Value.new(inbox_count)
      data["for_you_count"] = Crinja::Value.new(0)
      return data unless user

      data["viewer"] = Crinja::Value.new({"name" => user.handle, "initials" => user.initials})
      if organization
        data["org"] = Crinja::Value.new(entry(organization))
        data["for_you_count"] = Crinja::Value.new(Notify.unread(organization, user.github_id))
        data["orgs"] = Crinja::Value.new(Organizations::Directory.for(user).map { |listed| entry(listed) })
      end
      data
    end

    # The shell's values plus a page's own.
    def self.with(shell : Data, values) : Data
      data = shell.dup
      values.each { |key, value| data[key.to_s] = Crinja::Value.new(value) }
      data
    end

    def self.entry(organization : Organization) : Hash(String, String)
      {"name" => organization.login, "slug" => organization.slug, "initial" => organization.initial}
    end
  end
end
