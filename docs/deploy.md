# Deploying TeamSync to Render

This is the human checklist. `render.yaml` defines the service itself; this is
the ordered set of steps around it that a blueprint sync can't do for you.

## 0. Before you start

Production was 500ing on every page for ~2 months across 23 failed deploys,
while Render reported it healthy the whole time — `/up` (Rails' default health
check) never touches the database. That's fixed: `render.yaml` now points
`healthCheckPath` at `/healthz`, which runs a real query and returns 503 if the
database is unreachable. If a deploy fails now, the health check is doing its
job — look at the actual error in the deploy log rather than assuming it's fine
because the process booted.

## 1. Create a free external Postgres

Use **Neon**, not Render's own free Postgres, which expires 30 days after it's
created and is then deleted. (That's the other half of what caused the 23 failed
deploys: `db:migrate` in `bin/render-build.sh` fails against an expired
database. The old `databases:` block in `render.yaml` is commented out for this
reason; see the note there.) Neon's free plan has no expiry, and wakes up by
itself when the app connects. Supabase also works (with its session pooler, port 5432), but pauses a free project
after a week without use, which would leave the site down until you notice.

1. Create a free project on Neon, in **AWS US West 2 (Oregon)** to match the
   region in `render.yaml`.
2. Set the compute's **maximum size to 0.25 CU**. The free allowance is 100
   CU-hours a month: about 400 hours at that size, and far fewer if it's
   allowed to scale up.
3. Copy the **direct** connection string: in Neon's Connect dialog, turn
   **Connection pooling off**. Migrations need a direct connection.

## 2. Set environment variables in the Render dashboard

Everything below is `sync: false` in `render.yaml` — declared so it shows up
as something to fill in, but the value itself has to be set by hand.

| Variable | Where the value comes from |
|---|---|
| `DATABASE_URL` | The direct connection string from step 1 |
| `RAILS_MASTER_KEY` | `config/master.key` in this repo (don't commit it; copy its contents) |
| `CLOUDINARY_URL` | Your Cloudinary account's dashboard → API keys |
| `MAPBOX_PUBLIC_TOKEN` | Your Mapbox account → Tokens (the **public** token — this ships to the browser by design) |
| `APP_HOST` | Leave it empty unless you have a custom domain. Links in emails are built from it, and when it's empty the app uses the hostname Render gave the service. Don't guess that hostname: `team-sync.onrender.com` is someone else's app, so yours will be different |
| `MAILER_FROM` | The From: address for outgoing mail, e.g. `no-reply@yourdomain` |
| `SMTP_ADDRESS`, `SMTP_USERNAME`, `SMTP_PASSWORD` | Optional: your SMTP provider. It must accept port 2525 (already set in `render.yaml`), because Render's free plan blocks 25, 465 and 587. Brevo does: `smtp-relay.brevo.com` |
| `SMTP_DOMAIN` | Optional, defaults to the app's hostname |

Everything else in `render.yaml`'s `envVars` (`RAILS_ENV`, `WEB_CONCURRENCY`,
etc.) already has a literal value and needs nothing from you.

## 3. Deploy and watch the build log

Sync the blueprint (or push, if auto-deploy is on) and watch the build log for
`bundle exec rails db:migrate` actually succeeding — that step is what the
expired free Postgres broke before. A failure here means step 1 or 2 wasn't
completed correctly, not a code problem.

## 4. Add the demo data (optional)

Render's free plan has no shell, so run the seeds from your own machine against
the live database. **This deletes every user and board already in it.**

```bash
RAILS_ENV=production DATABASE_URL='<direct connection string>' \
  CLOUDINARY_URL='<your Cloudinary URL>' bin/rails db:seed
```

It needs `config/master.key` in place. Visitors can then sign in as
`demo@example.com` / `password`. That login is public, so anyone can change or
delete the demo's boards and cards. (The seeded accounts themselves can't be
closed, or have their email or password changed.) Run the same command again to reset
everything, and before showing the app to someone: due dates are set relative to
the day you seed.

## 5. Post-deploy verification

Do these in order, on the real deployed URL, before calling it done:

1. **Sign in.** Confirms the app boots and the database is reachable (the
   health check already told you this, but confirm it end to end).
2. **Load a board.** Confirms lists/cards render and asset precompilation
   worked.
3. **Open a board's map view and confirm it renders a map, not the error
   card.** If it shows the error card, `MAPBOX_PUBLIC_TOKEN` is missing or
   wrong — this was the exact bug this deploy fixes (the token wasn't
   declared in `render.yaml` at all before).
4. **Open the same board in two browsers (or one normal + one private
   window), signed in as two different users. Make a change in one — move a
   card, add a comment — and confirm it appears in the other without a
   reload.** Use a list with several cards in it. If the change doesn't appear, look for a WebSocket error in the
   browser console, and check that `WEB_CONCURRENCY` is `0`: live updates only
   work while the app is a single process.
5. **Request a password reset and confirm the page renders without a 500.**
   This exercises the mailer config (`APP_HOST`, `MAILER_FROM`, `SMTP_*`)
   even if you don't have inbox access to see the email itself land.
6. **Share a board with an address you can read that has no account.** The
   Share dialog should say "Invite sent to …" (not that it couldn't be sent),
   the email should arrive, and its link should open the sign-up page on
   your real domain with the address filled in. Signing up there should land
   you on the board. If Share says the invite couldn't be sent, SMTP isn't
   set up; the invite is saved, and the board's invite link still works.
7. **Set a card's due date to an hour from now and wait five minutes, with the
   board open.** The bell should show a due-soon notification for the card's
   members and watchers. That proves the job queue is running inside the web
   service. If nothing arrives, check that `SOLID_QUEUE_IN_PUMA` is `true` and
   look for `SolidQueue` lines in the log.

## What free hosting costs you

- The service sleeps after 15 minutes without traffic and takes about a minute
  to wake. Open it a couple of minutes before you demo it.
- Background jobs only run while it's awake, so a due-date reminder can be late,
  or missed if nobody visits before the card is due.
- Don't keep it awake with an uptime pinger. Neon's allowance (about 400 hours)
  is less than a full month, so the database would stop partway through and take
  the app with it until the next month.

To remove these limits, move the web service to a paid Render plan. Nothing in
the code changes, as long as it stays one instance. More instances, or jobs in
their own service, need a different live-update setup first: see
`config/cable.yml` and the end of `render.yaml`.
