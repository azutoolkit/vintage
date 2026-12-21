---
description: Find text in the code of every repository you can read, or in a review's code as the change leaves it.
---

# Search code

Vintage keeps a copy of each repository, so it can tell you where something is used without leaving the review.

## Search

Select **Search** in the header, or press `g` then `c`. From anywhere, open the palette (`Ctrl K`), type the
text and choose **Search code for ...**.

Results are grouped by repository, then by file. Each matching line is shown with its number and the line
before and after it, the match marked. For a repository on GitHub, a file name or line number opens that file
on GitHub at the commit that was searched.

| Field | What it does |
| :--- | :--- |
| Repository | One repository, or all you can read |
| Path | Only files whose path matches a glob: `src/**/*.rb`, `**/*.md` |
| Match case | Off by default: `delay` also finds `Delay` |
| Whole word | `delay` no longer finds `delay_for` |
| Regular expression | Reads the text as an extended regular expression: `retry(Policy\|Delay)` |

Without **Regular expression** the text is found exactly as you typed it, brackets and dots included.

## What is searched

- The **default branch** of each repository, at the commit Vintage last fetched. The result names that commit
  and how long ago it was fetched. A copy older than ten minutes is fetched again first, for up to three
  repositories a search.
- Only repositories you can read. Files your organization's policy hides from you
  ([visibility](../../reference/policy-file.md)) are left out, and their matches are not counted.
- Text files. Binary files are skipped.

## Search a change

On a review page, **Search this code** (above the files) searches that review's repository **as the change
leaves it**: the head of its latest revision that has been read. Use it to find the callers of a function the
change renames, including ones the diff does not touch.

## Limits

A search covers 20 repositories; pick one in **Repository** to search another. A repository answers with at
most 200 matching lines, 50 from one file, and says when there were more. Add a path filter or search for
something longer to narrow it. The full list is in [Limits](../../reference/limits.md).

## Agents

A connected agent has the same search as the tool
[`vintage_search_code`](../../reference/mcp-tools.md#vintage_search_code), over the repositories it was given.
