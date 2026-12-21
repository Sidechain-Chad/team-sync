# TeamSync

A Trello-style project board app for small teams: boards, lists, and cards, with
labels, due dates, checklists, attachments, and comments, all kept in sync live
across everyone looking at the same board. Built with Rails 7.1, Hotwire (Turbo +
Stimulus), Tailwind CSS v4, and PostgreSQL.

![A populated board, showing lists, cards, labels, and due dates](docs/images/board.jpg)

## Features

### Boards

- Custom cover: an uploaded photo or a deterministic generated gradient.
- Favoriting/starring, a "recently viewed" list, and closing/reopening a board
  (closing hides it from the default views; it isn't made read-only).
- Copying a board, with its lists, active cards, labels, and members.
- Trello's board menu: About this board (description), Settings (complete
  status and covers on card fronts), Labels, Print and Export as JSON, Leave
  board; a board is closed before it can be deleted.
- Board-wide activity feed, a map of every located card, and Trello-style
  search: a quick dropdown, plus an Advanced search page with filter chips and
  Trello's search operators (`@me`, `#label`, `board:`, `due:`, `is:`, `has:`, `sort:`…).
- Adding a member looks up an **existing** user by their exact email and
  attaches them directly. There's no invitation email or signup flow for a
  non-user, and the added person gets no notification about it.
- Owner vs. member: only the board's creator can close, reopen, or delete it, or
  manage its member list. Any member can otherwise use the board fully; cards,
  lists, labels, and comments have no further role distinction.

### Lists

- Drag-and-drop reordering, an advisory (non-blocking) WIP/card limit per list,
  one-time sort by due date/title/newest, archive-all-cards, and copying a list
  within the same board.

### Cards

- Labels, multiple members per card, due date **and** a separate start date
  (together driving date ranges in the Planner), checklists with progress bars,
  file attachments (the first image becomes the cover; Make cover and Remove
  cover change it, as in Trello), and a location that plots the card on a map.
- Comments with **@mentions** (typeahead against the board's members), merged
  live with a per-card activity log (moves, renames, due-date changes,
  completions, and more).
- Archive/restore, copying a card to another list, inline title editing, and
  drag-and-drop between lists.
- **Watching**, separately from being a member: both boards and individual
  cards can be watched, widening who gets notified without adding you as a
  member.

![The card detail view, with labels, due date, description, location map, and a live comment/activity feed](docs/images/card_modal.jpg)

### Notifications

Nine notification types (comments, @mentions, added/removed as a card member,
due-soon, moves/archives/attachments on watched cards, new cards on watched
boards), each independently toggleable in account settings. Unread count shows
as a live badge in the top nav, kept in sync over Action Cable without a
page reload. The bell's list groups notifications under their card (with its
board and list), and each one can be marked read or unread on its own.

### Planner and map

- A monthly **calendar grid** and a separate **agenda** list view, both showing
  every card with a due or start date across all of your boards; multi-day
  cards render as a single spanning bar rather than a chip per day.
- A cross-board **map** view (and a per-board one) plotting every card that has
  a location set.

![The planner's monthly calendar grid, with due-date chips and a multi-day spanning bar](docs/images/planner.jpg)

### Everything else

- **Keyboard shortcuts** with a discoverable help overlay (`?`): quick search
  focus, filtering, moving focus between cards, opening the focused card, and
  more.
- **Light and dark theming**, set server-side so there's no flash of the wrong
  theme on load.
- **Real-time multi-user sync** over Action Cable: card moves, list edits, new
  comments, activity entries, and the notification badge all update live for
  every other viewer of the same board.
- **An in-app help centre** at `/help`, with articles on the main workflows.

![The same boards view in dark mode](docs/images/dark_mode.jpg)

## Stack and architecture

- **Rails 7.1**, PostgreSQL.
- **Hotwire**: Turbo Drive/Frames/Streams for navigation and live updates,
  Stimulus for the rest of the client-side behavior. No SPA framework.
- **importmap-rails**, no Node build step. JavaScript dependencies (Stimulus,
  SortableJS, TipTap, etc.) are pinned and vendored into the repo rather than
  fetched from a CDN at runtime.
- **Tailwind CSS v4**, CSS-first configuration (`app/assets/tailwind/application.css`)
  via `tailwindcss-rails`, with no `tailwind.config.js`.
- **Active Storage** for uploads, backed by **Cloudinary** in development and
  production (disk storage in tests).
- **Solid Queue** for background jobs, **Devise** for authentication, and
  **Action Cable** (Postgres adapter) for broadcasts.

## Getting started

### Prerequisites

- Ruby 3.3.5
- PostgreSQL

There's no Node.js, Yarn, or npm dependency. JavaScript ships via importmap and
vendored files committed to the repo, and Tailwind's CLI comes bundled with the
`tailwindcss-rails` gem.

### Setup

```bash
git clone <repo-url>
cd team_sync
bundle install
bin/rails db:prepare
bin/rails db:seed
bin/dev
```

`bin/dev` runs the Rails server and Tailwind's watcher together. Tailwind's watch
mode needs a file-watching backend such as `watchman`. If CSS changes don't show
up live, that backend may not be installed: run `bin/rails server` and
`bin/rails tailwindcss:build` separately, and rebuild after each CSS change.

Seeding creates five boards that exercise every feature above: labels, members,
checklists, attachments, comments with mentions, notifications, a closed board,
and an archived card. A fresh install has real data to click through.

**Sign in as `demo@example.com` / `password`** once seeded. Every seeded user
shares that password; `db/seeds.rb` has the full list.

## Testing

The unit/integration suite (models, controllers, helpers) runs under minitest:

```bash
bin/rails test
```

The system suite drives a real headless Chrome via Capybara + Selenium, and
runs separately:

```bash
bin/rails test:system
```

**Known issue:** the system suite has an intermittent flake where a driven
interaction, such as a click or a form submit, produces no effect. There's no
error and no request. It isn't tied to one test, and it has historically
affected roughly 1 in 5 to 1 in 2 full-suite runs.

Three hypotheses have been tested and ruled out. The root cause is still unknown;
the surviving lead points at Turbo or Stimulus not having finished initialising.
The investigation and the retry-and-measure primitive built around it are
documented in `test/support/verified_interaction.rb`, with the diagnostic harness
in `test/support/click_diagnostics.rb`. If a system test fails as though nothing
happened, re-run it before assuming you broke something.

## Deployment

See **[`docs/deploy.md`](docs/deploy.md)** for the full checklist: environment
variables and where each value comes from, an external Postgres setup, and a
post-deploy verification list.

The Solid Queue **worker service is commented out** in `render.yaml` because it
runs on a paid Render instance. Production queues jobs through Solid Queue, so
without the worker none of them run. Two things depend on it:

- **Due-date reminders** don't fire.
- **Removed or replaced files** (attachments, board backgrounds, avatars) leave
  the app straight away but stay in Cloudinary, because the cleanup runs as a
  `purge_later` job.

Live updates and email don't use the queue, so they work without it. To enable
the worker, uncomment that block.

## Notable engineering decisions

**Theming by token redefinition.** Dark mode redefines the same `@theme` token
*values* under `[data-theme="dark"]`, so every `bg-surface-0`, `text-ink-700`,
and other token utility in use flips automatically. There are no `dark:` classes.

The server renders the theme into `<html data-theme>` on every request, so the
first paint is already correct and there's no flash. Two small pieces of
JavaScript keep it correct afterwards. Turbo Drive replaces `<body>` on a visit
but never touches `<html>`, so a `turbo:before-render` listener in
`app/javascript/application.js` copies the attribute across. The theme switcher
also sets it directly while saving the preference, so a change applies without a
reload.

**Conventions enforced by tests.** Dedicated tests guard a handful of app-wide
rules:

- No raw color in views or JavaScript outside the token system
  (`NoRawColourInViewsTest`), and no baked opacity on a token that's meant to
  theme (`NoBakedAlphaOnThemedTokensTest`). Both live in
  `test/integration/theme_tokens_test.rb`.
- No inline JavaScript handlers in views
  (`test/integration/no_inline_javascript_test.rb`).
- A `turbo_stream.replace` can't target a frame that doesn't re-emit itself
  (`test/integration/frame_replace_targets_test.rb`).
- Every notification action has a matching user preference
  (`test/integration/notification_coverage_test.rb`).
- Dropdowns carry the ARIA attributes a disclosure widget needs
  (`test/integration/dropdown_aria_test.rb`).
- z-index values come from one named ladder
  (`test/integration/z_index_layers_test.rb`).

**A single broadcast convention.** An action that changes shared state, such as
moving a card or completing a checklist item, broadcasts the result to everyone
subscribed to that stream. The actor is subscribed too, so their own HTTP
response renders nothing (`head :ok` or `:no_content`) and they get the update
the same way everyone else does.

Broadcast partials render with no session, so they can't contain anything
per-viewer, such as whether *you* are watching a card. A Stimulus controller
reveals that state client-side once the partial lands, checking it against the
current user.

**Cloudinary-native transform URLs where possible.** When an attachment's blob
lives on Cloudinary, the app builds image URLs with Cloudinary's own
transformation syntax instead of having Rails generate and process an Active
Storage variant. Cloudinary already does the resizing, so this is cheaper and
faster. Non-Cloudinary storage (disk, used in tests) falls back to ordinary
Active Storage variants, so the app behaves the same either way.

## Known limitations

- **No invitation flow.** Adding a board member requires them to already have an
  account under that exact email, and nothing tells them they were added.
- **No outgoing email in production until SMTP is configured.** Password reset
  and other Devise mail will raise an error rather than pretend to send.
- **Background jobs don't run in production until the paid worker is enabled.**
  Due-date reminders don't fire, and removed files stay in Cloudinary. See
  Deployment above.
- **No per-board roles.** Every member has the same permissions on a board they
  belong to. Only the owner is distinguished, and only for closing, reopening,
  and deleting the board and managing its members.
- **Closed boards stay editable.** Closing a board removes it from the default
  views, but a member with the URL can still edit its cards and lists.
- **The planner's calendar grid has no minimum column width.** On a narrow phone
  screen its seven day-columns keep shrinking with the viewport, so due chips
  get cramped and truncate well before the layout breaks.
- **Board- and list-level changes don't appear in the activity feed.** `Activity`
  records belong to a card, not a board or list, so renaming a list or closing a
  board leaves no trace there. Only things that happen *to a card* are logged.

## Linting

```bash
bundle exec rubocop
```
