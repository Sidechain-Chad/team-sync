# TeamSync

A Trello-style project board app for small teams: boards, lists, and cards, with
labels, due dates, checklists, attachments, and comments, all kept in sync live
across everyone looking at the same board. Built with Rails 7.1, Hotwire (Turbo +
Stimulus), Tailwind CSS v4, and PostgreSQL.

**Live demo: [team-sync-2fcc.onrender.com](https://team-sync-2fcc.onrender.com)**.
Sign in as `demo@example.com` / `password`. It runs on free hosting, so the
first visit after a quiet spell takes about a minute to load. Everyone shares
that login, so its email and password can't be changed.

![A populated board, showing lists, cards, labels, and due dates](docs/images/board.jpg)

## Features

### Boards

- Custom cover: an uploaded photo or a deterministic generated gradient.
- Favoriting/starring, a "recently viewed" list, and closing/reopening a board
  (closing hides it from the default views, and nobody can change it until it's
  reopened).
- Copying a board, with its lists, active cards, labels, and members.
- Trello's board menu: About this board (description), Settings (complete
  status and covers on card fronts), Labels, Print and Export as JSON, Leave
  board; a board is closed before it can be deleted.
- Board-wide activity feed, a map of every located card, and Trello-style
  search: a quick dropdown, plus an Advanced search page with filter chips and
  Trello's search operators (`@me`, `#label`, `board:`, `due:`, `is:`, `has:`, `sort:`…).
- **Sharing, as in Trello.** Share board takes an email address: someone with
  an account joins straight away and gets an "added you to this board"
  notification; someone new gets an invite email, shows as **Invited** until
  they sign up (or sign in) from its link, and can be cancelled. A
  board can also have an **invite link** that anyone signed in can use to
  join, which can be copied, replaced or deleted. Joining always goes
  through a secret token, never an email match, because email addresses
  aren't verified.
- **Admins and members, as in Trello.** The role is chosen when sharing and can be
  changed later. Admins close, reopen and delete the board and change roles; its
  creator is always one. Members add and remove people too, unless an admin limits
  that to admins, but can't remove an admin. Cards, lists, labels, and comments
  have no further role distinction.
- **Join requests, as in Trello.** Opening a board you aren't on offers **Ask to
  join**. Its admins get a notification, and add you (as a member or an admin) or
  decline in Share. The page and the answer are the same whether or not the board
  exists, so going through board ids tells nobody anything, and asking is limited
  to 10 times an hour.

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

Eleven notification types (comments, @mentions, added/removed as a card member,
added to a board, join requests, due-soon, moves/archives/attachments on watched cards, new
cards on watched boards), each independently toggleable in account settings. Unread count shows
as a live badge in the top nav, kept in sync over Action Cable without a
page reload. The bell's list groups notifications under their card (with its
board and list), and each one can be marked read or unread on its own.

### Planner and map

- A monthly **calendar grid** and a separate **agenda** list view, both showing
  every card with a due or start date across all of your boards; multi-day
  cards render as a single spanning bar rather than a chip per day. On a phone
  the calendar becomes a list of the days with cards, today first.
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
- **Installable** as an app on phones and desktops.
- **Clear about the connection.** If it drops while a page is open, a notice says
  so and that changes won't be saved, and another says when it's back. Opening a page with no connection shows a
  "You're offline" page, whose **Try again** button leads back to the page you
  wanted. Boards aren't saved on the device, because they're private.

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
  **Action Cable** for broadcasts (in-process, so no Redis).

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

### Email in development

Nothing is sent from development. [letter_opener](https://github.com/ryanb/letter_opener)
renders each email (board invites, password resets) to `tmp/letter_opener/`
and tries to open it in your browser. If no browser opens (on WSL, for
instance), open the newest `rich.html` under `tmp/letter_opener/` yourself.
Links in it point at `localhost:3000`.

To try a board invite: open a board, click **Share**, and enter an address
that has no account. Open the email from `tmp/letter_opener/`, follow its
link in a private window, and sign up with that address; you land on the
board as a member.

## Testing

The unit/integration suite (models, controllers, helpers) runs under minitest:

```bash
bin/rails test
```

GitHub runs it on every pull request too (`.github/workflows/tests.yml`).

The system suite drives a real headless Chrome via Capybara + Selenium, and
runs separately:

```bash
bin/rails test:system
```

Run the two suites one after the other, never at the same time: they share
the test database. Tests never send email. Messages are captured in
`ActionMailer::Base.deliveries` (`assert_emails` in a test), and
`test/mailers/` renders every email the app sends, which is what catches a
missing mail host before production does.

**Known issue:** a system test occasionally fails because a click had no
effect: no error, no request. It used to hit roughly 1 in 5 to 1 in 2 full
runs. In late December 2026 it hit 2 of 25 full runs, and none of 25 targeted
runs under heavy CPU load. The cause is still unknown, but the second catch
narrowed it: no click event reached the page's `document` at all, and the app
server received nothing. So the app's own handlers never saw the click.
Either the browser never delivered it, or SortableJS swallowed it. SortableJS
listens on `document` to drop "the next click" after a drag, using
`stopImmediatePropagation`.

A catch on 2026-12-29, on the sign-in page, points to the browser. Three clicks
in a row did nothing, and the window received no mouse events from any of them.
The window hears a click before `document` does, so SortableJS can't have
swallowed those. Why the browser didn't deliver them is still unknown.

Two other causes are ruled out:

- **A session leaking between tests.** That was a separate failure ("Unable to
  find field Email"), fixed on 2026-12-26.
- **Turbo or Stimulus still starting.** Retried clicks also failed with both
  fully running.

The clicks known to be affected go through `verified_interaction`
(`test/support/verified_interaction.rb`). It retries the click and, for each
failed attempt, prints:

- every pointer, mouse and click event the window received, with its target,
  position, whether it was cancelled, and whether the click reached
  `document`. A click that reached the window but not the document was
  swallowed; no events at all means the browser never delivered it;
- the requests the app server received during that attempt
  (`test/support/server_request_log.rb`).

If a system test fails as though nothing happened, rerun it, and keep the
`[verified_interaction retry …]` lines from the output.

## Deployment

The app runs for free: a free [Render](https://render.com) web service, a free
[Neon](https://neon.com) Postgres database, and Cloudinary's free plan for
uploads. **[`docs/deploy.md`](docs/deploy.md)** has the steps, the environment
variables, and a list of things to check afterwards.

Render has no free background workers, so the web process also runs the job
queue. `SOLID_QUEUE_IN_PUMA` (set in `render.yaml`) starts Solid Queue in
threads inside Puma. That covers due-date reminders and deleting removed files
from Cloudinary. The whole app is one process, which measured about 170 MB of
the free plan's 512 MB in a local production-mode run.

What free hosting costs you is listed under [Known limitations](#known-limitations).

### Email in production

Email is optional. Production sends it over SMTP with any provider that accepts
**port 2525**, because Render's free plan blocks the usual ports (25, 465 and
587). Brevo is one that does. Set these in the Render dashboard:

| Variable | What it's for |
|---|---|
| `MAILER_FROM` | The From: address. Your provider must allow sending from it |
| `SMTP_ADDRESS`, `SMTP_USERNAME`, `SMTP_PASSWORD` | Your provider's SMTP server and credentials |
| `SMTP_PORT` | Already `2525` in `render.yaml` |
| `SMTP_DOMAIN` | Optional, defaults to the app's hostname |
| `APP_HOST` | Only for a custom domain. Links in emails use it; when it's unset they use the hostname Render gave the service |

Until SMTP is set up:

- **Password resets fail with an error** on purpose, rather than claiming an
  email was sent.
- **Board invites are still saved.** The invited person shows as Invited in
  Share, and whoever shared is told the email couldn't be sent and to send the
  board's invite link instead. The invite link needs no email at all.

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

From free hosting:

- **The first visit after a quiet spell is slow.** Render puts a free service to
  sleep after 15 minutes without traffic, and waking it takes about a minute.
- **Due-date reminders can be late or missed.** They're checked every 5 minutes,
  but only while the app is awake. A waiting reminder goes out after the next
  visit; if nobody visits before the card is due, it isn't sent.
- **Monthly limits.** Render gives 750 free hours a month, and Neon's free plan
  gives a database about 400 hours at its smallest size. Past either one, the
  app is down until the next month. Normal use with sleep stays well under
  both; keeping the app awake around the clock with an uptime pinger doesn't.
- **One instance, one process.** Live updates are passed around in memory, so
  running more than one would need Solid Cable or Redis first. Render may also
  restart a free service at any time.

From the app itself:

- **Email isn't set up on the live demo yet.** Password resets show an error
  rather than pretend to send, and board invites are saved but not emailed, so
  invite people with the board's invite link instead (see
  [Email in production](#email-in-production)).
- **Invites aren't tied to the invited address.** Whoever opens an invite's
  link joins the board, whatever address they sign up with, as with Trello's
  invite links. Emails aren't verified, so matching on the address would
  prove nothing.
- **List renames, moves and colours don't appear in the activity feed.** As in
  Trello, which records them without showing them. Board events (created,
  renamed, closed and reopened, lists added, archived and restored, members
  added, invited and joined, roles changed) do.
- **A card that spans thousands of years slows the planner's calendar.** The
  calendar works out every day between a card's start and due dates, not just
  the ones in the month on screen. A card due in the year 9999 adds about 2.5
  seconds each time the calendar loads.

## To do

To get the live app fully working:

- [ ] Set up an SMTP provider, so password resets and board invites are emailed.
- [ ] Move to a paid instance if reminders must always be on time, or the
      first-visit wait matters. No code changes are needed.
- [ ] Verify email addresses at sign-up.
- [ ] Find the cause of the occasional system-test click that does nothing (see
      [Testing](#testing)).

Features not built yet. Both have a "coming soon" button in the board header:

- [ ] **Automation**
  - [ ] Rules: when something happens to a card (it's moved to a list, completed,
        labelled), do something else (move it, add a label or member, set a date).
  - [ ] Card and board buttons that run a set of actions on a click.
  - [ ] Scheduled and due-date commands, such as "every Monday, archive the
        cards in Done". On free hosting these would only run while the app is
        awake, like reminders.
  - [ ] A log of each run, and a guard against rules that trigger each other.
- [ ] **Power-Ups**
  - [ ] A per-board page to turn each one on or off.
  - [ ] A first integration or two, such as posting board activity to Slack, or
        attaching Google Drive files and GitHub pull requests to cards.
  - [ ] Encrypted storage for each integration's credentials.

## Linting

```bash
bundle exec rubocop
```
