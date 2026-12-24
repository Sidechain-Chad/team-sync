---
title: Search, filters, and shortcuts
category: Finding things
position: 1
---

## Search

Click the search field in the top bar, or press `/` from anywhere on a board. With nothing typed, it shows the boards you viewed most recently. Type and it shows matching boards, and cards whose names have a word starting with what you typed ("che" finds *Checkout*, not *schema*), each card with its board and list.

Press Enter, or click **Advanced search** at the bottom, for the full search page. Its filters on the left (last updated, a board, starred boards only, sort by last updated) each add a search operator to your query, and you can type these operators yourself too:

- `@me` or `@name` for a member's cards, `#label` for a label (by name or colour)
- `board:name` and `list:name` (put quotes around names with spaces: `list:"to do"`)
- `name:`, `description:` or `comment:` to search that part of a card
- `is:complete`, `is:incomplete`, `is:starred`, `is:archived`
- `has:attachments`, `has:description`, `has:cover`, `has:members`
- `due:day`, `due:week`, `due:month`, `due:overdue`, `due:complete`, `due:incomplete`
- `edited:` and `created:` with `day`, `week`, `month`, `year` or a number of days
- `sort:edited`, `sort:created`, `sort:due`

Click the ⓘ beside the search box for the list. Closed boards, and cards on them, never appear in search. Archived cards appear only with `is:archived`.

## Filter a board

Click **Filter cards** in a board's header, or press `f`. The **Keyword** field is focused straight away: type to show only cards whose title contains it. Below it are four groups:

- **Card status:** marked as complete, or not.
- **Due date:** no dates, overdue, or due in the next day, week or month (counted from now, so the view stays right on a page left open).
- **Labels:** including **No labels**.
- **Members:** including **Unassigned**.

With **Any match** (the default), checking several options in a group shows cards with any of them; with **Exact match**, a card needs all of them. Either way, checking options in different groups, or adding a keyword, narrows further. Press `q` to toggle the cards assigned to you, and `x` to clear every filter.

Filtering only changes what's visible on screen; nothing about the cards changes. The active filters are kept in the page address, so reloading the board or sharing its link shows the same filtered view.

## Keyboard shortcuts

Press `?` on a board to see the full list. They follow Trello's: card shortcuts act on the card under your mouse pointer, or the card you've selected with the arrow keys, or the card you have open.

- `/` focuses search, and `b` opens the board switcher.
- `f` opens the filter with its keyword field focused; `q` shows only your cards and `x` clears every filter.
- Arrow keys (or `j` and `k`) select cards, within a list or across to the next one. `Enter` opens the selected card.
- `n` opens a new card right after the selected one. `e` opens the quick editor for it.
- `Space` assigns or unassigns you. `l`, `m` and `d` open the card at its labels, members or due date.
- Number keys `1` to `0` toggle the label of that colour: green, yellow, orange, red, purple, blue, sky, lime, pink, black.
- `s` watches or unwatches the card. `c` archives it.
- `,` and `.` move the card to the bottom of the list on its left or right; `<` and `>` move it to the top.
- `Ctrl+C` (`Cmd+C` on a Mac) over a card copies it and `Ctrl+X` cuts it; then `Ctrl+V` with the mouse over another list puts the copy, or the card itself, at the bottom of that list. When you have text selected or are typing, these keys copy and paste text as usual.
- `;` shows or hides label names on the board. Clicking any label on a card tile does the same.
- In an open card, the left and right arrows open the previous and next card in the list, `t` edits the title and `-` adds a checklist.
- `Esc` closes whichever is open on top: the shortcuts overlay first, then a popover or the filter, then the card. Inside an open card, if you're typing in a field, the first `Esc` only leaves that field (a title edit is discarded, a description is kept as a draft); press it again to close the card.

Shortcuts only work on the board screen. They're not active on the planner, the map, or account pages.

To turn them off, open **Account, Settings** and untick **Enable keyboard shortcuts** under **Accessibility**. `Esc` keeps closing things either way.
