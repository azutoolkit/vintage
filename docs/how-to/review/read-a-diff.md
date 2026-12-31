---
description: Read a change in one column or two, keep track of the files you have read, and see who last changed a line.
---

# Read a diff

A review page draws each changed file as a diff. You choose how it is laid out, and you can ask who last
changed the lines a file's change touches.

![The diff of a review: files by risk, a thread under its line, and the bar with the reading progress](../../assets/diff.webp)

## Keep track of what you have read

Tick **Viewed** in a file's header, or press `V`: the file folds, the next one opens, and the bar at the bottom counts
"2 of 5 viewed". The marks are kept in your browser and nobody else sees them. They follow the change, not the
revision: a file whose change is the same in the next revision stays viewed, and one that changed comes back.
The marks need JavaScript.

`F` hides the file list to give the code the whole width. On a narrow screen the list starts hidden.

## Claims beside the code

What the author claims about a line stands above that line, marked "Claim". It is there to be checked: Vintage
only found that the line is in the change.

**Threads and claims** in the bar at the bottom (`D`) lists all of them beside the diff, each linked to its line.
The bar also steps through the risky hunks, leads to your pending comments and, when you may approve, approves the
revision.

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
