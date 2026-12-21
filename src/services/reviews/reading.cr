module Vintage
  module Reviews
    # How the viewer asked to read a review's diff: old beside new (`split`), and the one file to blame.
    record Reading, split : Bool = false, blame_file : Int64? = nil, blame : Blame::Result? = nil do
      UNIFIED = "unified"
      SPLIT   = "split"

      # Keeps a view named in the address as the person's own, and answers the one in force.
      def self.view(user : User, asked : String) : String
        if (asked == SPLIT || asked == UNIFIED) && asked != user.diff_view
          user.update!(diff_view: asked)
          user.diff_view = asked
        end
        user.diff_view == SPLIT ? SPLIT : UNIFIED
      end

      # Blame for the file `asked` names, when the page draws it for this viewer. `view.files` holds only
      # the files the viewer's visibility shows, so a hidden file is never blamed.
      def self.for(user : User, organization : Organization, view : Workspace, asked_view : String, asked_blame : String) : Reading
        split = view(user, asked_view) == SPLIT
        id = asked_blame.to_i64?
        revision = view.selected
        shown = id && !view.comparing? ? view.files.find { |file| file.id == id && file.drawn } : nil
        return new(split) unless shown && revision && revision.ready?
        new(split, id, Blame.of(organization, view.repository, revision, shown.change))
      end
    end
  end
end
