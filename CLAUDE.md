# CLAUDE.md

Guidance for Claude Code in this folder and every repo under it. `README.md` is the overview of the Pis: read
"Two Pis" and "What differs per Pi" before deploying anything.

## Every deploy goes to both Pis (owner, 2026-12-13)

There are two Pis, `pi` and `pi2`, and they are meant to run the same code. **A deploy of any repo here is not done
until it is on both.** Each repo's `deploy.sh` targets one Pi at a time (default `pi`); the other is
`<REPO>_HOST=pi2 sh deploy.sh` (host variables in README, "Where each piece comes from").

- **One Pi at a time, never both at once.** Deploy to `pi`, check that it came up (the repo's README says how),
  then deploy to `pi2`. For `pmus-relay` this is required: it restarts the relay, and both relays restarting
  together leaves the bot no path for PM US orders. A failed deploy on the first Pi stops the second.
- **A service installed but stopped on a Pi still gets the deploy**, without `--start`, so it starts on current
  code. Which services run on which Pi is README "What each service does on each Pi". Starting one is the owner's
  decision, never part of a routine deploy.
- **Per-Pi settings are not code.** Each Pi has its own keys, tokens, spare-drive id, VPN names and so on (README,
  "What differs per Pi"). Never copy them from one Pi to the other, and pass a per-Pi flag (`--spare-id`,
  `--firewall`) only with that Pi's value, and only when it is changing.
- **Ask the owner before deploying**, as each `deploy.sh` header says. One OK covers both Pis of the same change.
- **When handing back, name the revision on each Pi** (`/opt/<repo>/REVISION`). If one Pi did not get the change,
  say which and why, so it is not forgotten.

Data the bot generates for a Pi (for example `feed-capture/endpoints.json`, from sports-trader's
`scripts/feed_capture/gen_endpoints.py`) follows the same rule: commit the copy, then deploy it to both Pis.
