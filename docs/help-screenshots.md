# README and help centre screenshots

How to retake any of these identically. All are captured by
`docs/capture-screenshots.cjs` (Playwright, run from the command line) against
the seeded development database.

## What's captured

Viewport 1440x900 at device scale factor 2 (a 2880x1800 capture), no scroll,
downsampled to 1100px wide and saved as JPEG at quality 0.8. Where a README
image and a help centre image show the same view, they're the same capture.

| File(s) | Theme | Route | Seeded record |
|---|---|---|---|
| `docs/images/board.jpg`, `public/help-images/board-light.jpg` | light | `/boards/1` | Board #1, "Product Launch" |
| `public/help-images/board-dark.jpg` | dark | `/boards/1` | same |
| `docs/images/card_modal.jpg`, `public/help-images/card-modal-light.jpg` | light | `/boards/1`, then card #11's tile is clicked to open the modal | Card #11, "Book the launch venue" (Product Launch board) |
| `public/help-images/card-modal-dark.jpg` | dark | same | same |
| `docs/images/planner.jpg`, `public/help-images/planner-light.jpg` | light | `/planner` | No specific record; the current month for the demo user |
| `public/help-images/planner-dark.jpg` | dark | same | same |
| `docs/images/dark_mode.jpg` | dark | `/boards` | The demo user's boards index |

The seeds use dates relative to the day they run, so reseed right before
capturing or every due date shows as overdue. No seeded card has both a
checklist and a location; card #11 is used for its location map.

## Playwright stays out of the repo

The repo has no Node dependency, so Playwright is not installed in it: no
`package.json`, `node_modules` or lockfile, anywhere in the repo. Install it in
a scratch directory outside the repo instead (last run: `C:\pw-capture` on
Windows, Node 24, Playwright 1.55.0). The script resolves `playwright` from
the directory you run it in, not from its own location.

```bash
mkdir pw-capture && cd pw-capture
npm init -y
npm install playwright@1.55.0
npx playwright install chromium
```

## Steps

1. Back up the development database if it has anything worth keeping
   (`pg_dump -Fc team_sync_development -f tmp/db_backups/<name>.dump`), then
   `bin/rails db:reset` for a clean, current seed. If the dev server is running
   (so the database can't be dropped), truncate every table with
   `RESTART IDENTITY` and run `bin/rails db:seed` instead: the shots depend on
   fixed ids (card #11), and `db:seed:replant` doesn't reset them.
2. `bin/rails tailwindcss:build`, then start the server on port 3000
   (`bin/rails server`). `MAPBOX_PUBLIC_TOKEN` must be set, or the card
   modal's static map is blank.
3. Set the demo user's theme in the database directly, not through the UI,
   so the very first server-rendered response already carries the right
   `data-theme`:
   `bin/rails runner 'User.find_by(email: "demo@example.com").update!(theme: "light")'`
4. From the Playwright directory:
   `node <repo>/docs/capture-screenshots.cjs light`
5. Repeat steps 3 and 4 with `dark`.
6. Set the theme back to `"light"` afterwards. Screenshots should never be the
   reason a seeded account is left in a non-default state.

The script signs in as `demo@example.com` / `password` through the real
sign-in form and reuses that session. It disables animations and transitions
(the completion toggle's pop, the auth page's drift), waits for fonts, every
image including the static map, and network idle rather than sleeping, then
blurs focus and parks the pointer so no hover state or focus ring is captured.
It refuses to capture if the page's `data-theme` doesn't match the theme it
was asked for. Set `BASE_URL` to capture from somewhere other than
`http://localhost:3000`.

Help centre images live in `public/help-images/`, served as plain static files
rather than through the asset pipeline, since the markdown articles reference
them with a literal `<img src="...">` and have no access to Rails'
`asset_path`. Each article shows a `--light` and a `--dark` image and
`application.css` hides whichever doesn't match `data-theme`.
