---
description: Read a change one column or two, and see who last changed the lines it rewrites.
---

# Read a diff

A review page draws each changed file as a diff. You choose how it is laid out, and you can ask who last
changed the lines a file's change touches.

## One column or two

Above the files, **Unified** and **Split** switch the layout:

| Layout | What you see |
| :--- | :--- |
| Unified | One column: removed lines, then the lines that replace them. The default |
| Split | The old file on the left and the new one on the right. A run of removed lines sits beside the lines that replace it, row by row; where one side is longer, the other is left empty |

Vintage remembers your choice: the next review opens the same way, on any device you sign in on. The switch
is also in the command palette ("Diff layout"). Comparing two revisions (`v1 → v2`) follows the same layout.

Commenting works the same in both layouts: select a line number to comment on that line. In the split layout
the thread appears under the whole row.

On a screen narrower than 900 pixels the two sides are stacked, removed above added, so the page never
scrolls sideways.

## Who last changed these lines

Select **Blame** in a file's header. A column appears beside the file's earlier lines:

- the commit that last changed the line, its author and how long ago. Point at the entry to read the commit's
  subject;
- where Vintage landed that commit, the entry is a link to its review (for example **V-12**);
- a run of lines from one commit names it once.

The answer is for the file **as it was before this change** (at the revision's base commit), for the lines the
diff shows. Added lines have no entry: they belong to the change you are reading. **Hide blame** removes the
column.

Blame is not offered:

- for an added file, a binary file, or a file whose change is too large to show;
- while you compare two revisions;
- for more than one file at a time, or for a change that touches more than 2,000 earlier lines of one file;
- for a file your organization's policy hides from you ([visibility](../../reference/policy-file.md)).

Agents have no blame tool.
