# The Pi

An overview of the home Raspberry Pi: what it is for, the machine, what runs on it, where each piece comes from,
and how a second Pi will match it. Add to it as services come and go. This folder is also how a second machine
gets the code: see [This folder and the second machine](#this-folder-and-the-second-machine).

## What it is for

The trading bot (`sports-trader`) runs on a VPS in Norway. Some things it needs can only be done from a US home
address, or are better done there, so the Pi does them:

- **Places Polymarket US orders.** PM US refuses order writes from the Norway VPS (geo-blocked since 2026-08-28).
  The Pi's `pmus-relay` signs and sends them from a US residential IP. This is the most important job on the Pi:
  it carries every PM US order.
- **Reads league feeds** that refuse the VPS or are faster from here (`feed-relay`), and serves them to the bot.
- **Records game state** from Kalshi, ESPN, NCAA and Polymarket for later analysis (`feed-capture`).
- **Watches for trouble:** a Claude Code agent answers the bot's Discord alerts (`alert-agent`), and the venues'
  API changelogs are checked twice a day (`changelog-watch`).
- **Travel VPN:** a VPN that exits from the home IP, for use abroad (`pi-vpn`).

The bot reaches the Pi over Tailscale. From outside the LAN, only Tailscale and the VPN (through an outbound
Cloudflare tunnel) reach it.

## The machine

| | |
|---|---|
| Hardware / OS | Raspberry Pi 5, 4 GB, Debian 13 (trixie), Samsung PRO Endurance 32 GB SD card (29 GB usable). Hostname `pi` |
| Boot backup | A clone of the SD card on a SanDisk Ultra 64 GB in the USB reader, in a blue USB 3 port (disk id `97879b36`). Boot order SD → NVMe → USB, so it boots on its own if the card dies. See [Spare boot drive](#spare-boot-drive) |
| SSH | `ssh pi` (over Tailscale, `pi.tailf0f0b7.ts.net`) or `ssh pi-local` (LAN, `pi.local`). User `byron`, keys only, no password login. Two keys are accepted: the desktop's (`~/.ssh/id_ed25519_pi`, comment `pi-homeserver`, no passphrase) and the Mac's. With the desktop off, the Mac is the only way in |
| Addresses | In Portland: LAN `192.168.1.197` on eth0 (wlan0 `.198` also up as a backup). These change at every site; Tailscale `100.67.30.77` never does |
| DNS | Tailscale MagicDNS (`100.100.100.100`), which forwards to the router (`192.168.1.1` in Portland) |
| Firewall | `ufw`. Relay ports 8790/8791 are open only to the trading VPS (`100.119.195.5`) over Tailscale. SSH is open on Tailscale and the LAN. UDP 41641 is open for direct Tailscale connections. Full list in "Set up by hand" |
| Recovering on its own | Boots on power restore. The hardware watchdog reboots it after a 1-minute hang. `net-watchdog` reboots it after 15 minutes with no internet and no Tailscale. Security updates install unattended, but **nothing reboots for a new kernel**: when `/var/run/reboot-required` exists, `sudo reboot` at a quiet time |
| Restarting it remotely | **`sudo reboot`, never `sudo poweroff`.** A Pi that is powered off stays off until someone unplugs it and plugs it back in |
| Clock | No RTC battery. After a boot with no network the clock starts at 2026-10-31 (the last time saved before chrony replaced timesyncd) until chrony syncs, so the first log lines of such a boot carry that date. Harmless: pmus-relay waits for the sync |

## What runs on it

### From the repos in this directory

Each is its own git repo. Each repo's README has the details and current status.

| Repo / unit | What it does | Network | systemd limits |
|---|---|---|---|
| `pmus-relay` | Places Polymarket US orders for the Norway `sports-trader` bot. Has a dead-man switch that cancels all open orders if the bot goes quiet for 5 minutes. **Carries real orders: deploy only with the owner's OK** | Listens on `:8790` (VPS only). One pooled HTTPS client to `api.polymarket.us` | none, on purpose: it is the one service that must survive |
| `feed-relay` | Fetches league feeds (NBB, LNB, HockeyTech, Liiga, VTB, SX Bet) and serves game states to the bot | Listens on `:8791` (VPS only). ≤2 pooled HTTPS connections per collector plus websockets. Backs off up to 60 s on errors | 300 MB, 1 core, 64 tasks |
| `alert-agent` | Discord bot: reads #critical, runs a Claude Code investigation, reports to #agent. Triages the changelog-watch outbox. Its own feed-capture checks stay off (`FEED_CAPTURE_STATUS` unset): pi-health has them | Outbound only (Discord, Anthropic, GitHub, the VPS for log pulls). LAN and Tailscale blocked by `IPAddressDeny` | `alert-agent.slice`: 2 cores, 2 GB |
| `changelog-watch` (timer) | Pulls venue API changelogs twice a day and writes diffs to an outbox for alert-agent | A few HTTPS fetches twice a day | 128 MB |
| `feed-capture` (+ `feed-capture-copy.timer`) | Game-state recorder (Kalshi, ESPN, NCAA, Polymarket), taking over from the desktop recorder. The timer copies closed days to the boot-backup drive each Sunday. See its README for rollout status | Outbound only, pooled HTTPS plus 2 websockets, about 7.3 GB/day in. LAN and Tailscale blocked | 300 MB, 25% of a core, 64 tasks (set from `pi`'s measurement, 2026-11-24) |

pmus-relay also holds two Pi-wide tools in `deploy/pi/`: `net-watchdog` (+ its timer) and `clone-spare`.

### Health: `pi-health`

`pi-health.timer`, from the `pi-health` repo, checks every 2 minutes that each service is actually working, not just
running: enabled units that are down, failed units (timer jobs included), crashes, bursts of error lines, DNS, the
clock, Tailscale, the SD card, feed-capture's heartbeat and weekly copy, and both legs of an order: the round
trip to the VPS (and whether Tailscale goes direct) and a PM US request, each against the Pi's own 7-day normal. It posts **one** line to #info when a
problem starts, naming the Pi, and nothing while it lasts or when it clears. A Pi that is off or offline cannot
post; the bot alerts on that, because both Pis' relays stop answering. Its README lists every check.

### Travel VPN (`pi-vpn`)

Source: the `pi-vpn` repo in this directory (a plain folder at `C:\Users\Byron\code\pi-vpn` until 2026-11-22,
copied to the Pi by hand). Its README has the design, the moving-day and pre-trip checklists, and how to set up
the VPN on a new Pi.

| Unit | What it does |
|---|---|
| `xray` | VLESS over WebSocket on `127.0.0.1:10080` (reached through the tunnel), and VLESS-REALITY on TCP 443 |
| `hysteria` | Hysteria2 on UDP 443 |
| `cloudflared` (+ `cloudflared-restart.path`) | Outbound Cloudflare Tunnel `pi-static` for `static.edwindover.com`. Restarted when unattended-upgrades updates it |
| `vpn-sub` | Serves the Hiddify subscription on `127.0.0.1:10081`, reached through the tunnel |
| `duckdns.timer` | Keeps the DuckDNS name pointed at the home IP |
| `vpn-qos` | Upload priority: the relay first, the VPN gets the rest. Does nothing until `UP_MBIT` is set |
| `vpn-upnp.timer` | Installed, not enabled. Router port mapping, for when the direct ways in are opened |

TCP/UDP 443 are closed in `ufw` until they are needed; only the Cloudflare entries are live. All VPN services are
capped at 800 MB and run at lower CPU/IO weight than the relay.

### Stock and OS services

| Unit | What it does |
|---|---|
| `tailscaled` | Tailscale: SSH, VPS ↔ Pi relay traffic, MagicDNS |
| `chrony` + `chrony-wait` | Clock. Replaces `systemd-timesyncd`. pmus-relay waits for the clock to sync before it starts, because PM US rejects signatures more than 30 s off and the Pi has no RTC battery |
| `ufw` | Firewall |
| `NetworkManager` | Ethernet first (route metric 100); saved Wi-Fi carries traffic only when the cable is out (metric 600). Two saved networks: `Google Wifi` (Portland, kept on purpose as a fallback) and `sf-wifi` (password not yet verified: check it in SF). On Wi-Fi alone the relay and the Cloudflare VPN path work; the direct VPN ways in, UPnP and `vpn-qos` assume eth0 |
| `unattended-upgrades` | Security updates, plus cloudflared from Cloudflare's apt repo |
| `ssh`, `avahi-daemon`, `cron`, `bluetooth`, `cloud-init` | Stock Raspberry Pi OS / Debian. Nothing of ours uses bluetooth or cron |

## Where each piece comes from

A rebuilt or second Pi gets each piece from one of two places.

**1. A git repo in this directory.** Each has a `deploy.sh` that ships only the committed HEAD, writes the commit
to a `REVISION` file and takes the target Pi as an ssh host name (default `pi`):

| Repo | Host variable | What `deploy.sh` does | Starts anything? |
|---|---|---|---|
| `pmus-relay` | `PMUS_RELAY_HOST` | Prepares and tests `/opt/pmus-relay.new` (its own venv, the running `.env` copied in), swaps it in only if the tests pass, keeps `/opt/pmus-relay.old`, installs the unit and its clock gate, restarts. On a new Pi: user, venv, a dry-mode `.env` with no PM US key | Only with `--start` |
| `feed-relay`, `feed-capture` | `FEED_RELAY_HOST`, `FEED_CAPTURE_HOST` | Prepares `/opt/<repo>.new`, swaps it in, keeps `/opt/<repo>.old`, runs its `install.sh` (user, config, units) | Only with `--start` |
| `alert-agent` | `ALERT_AGENT_HOST` | Same pattern as feed-relay | Only with `--start` |
| `changelog-watch` | `CHANGELOG_WATCH_HOST` | Tests `/opt/changelog-watch.new`, swaps it in only if they pass, keeps `.old`, user, units | Only with `--start` (baseline run + timer) |
| `pi-health` | `PI_HEALTH_HOST` | Tests `/opt/pi-health.new`, swaps it in, keeps `.old`, user, empty webhook files, units | The timer, always (it only reads) |
| `pi-vpn` | `PI_VPN_HOST` | Installs scripts, units and docs from a temporary copy. Never secrets, binaries, ufw or restarts. `--check` only reports | Never |

All of them restart a service that is already running, so it picks up the new code (pi-vpn excepted).
**pmus-relay carries real orders: deploy it only with the owner's OK.**

**2. Set up by hand on the Pi, in no repo.** These are lost on a fresh install unless redone:

- Raspberry Pi Imager settings: Raspberry Pi OS Lite 64-bit, the hostname, user `byron`, SSH with **public keys
  only**, both keys (the desktop's `id_ed25519_pi.pub` and the Mac's). Wi-Fi can be added later.
- Boot order `BOOT_ORDER=0xf461` in the EEPROM (`sudo rpi-eeprom-config --edit`).
- `cgroup_enable=memory` at the end of `/boot/firmware/cmdline.txt`. Without it every `MemoryMax` above is
  silently ignored. Check: `memory` appears in `/sys/fs/cgroup/cgroup.controllers`.
- `noatime` on `/` in `/etc/fstab`.
- `/etc/systemd/journald.conf.d/sd-card.conf`: `Storage=persistent`, `SystemMaxUse=64M`, `SyncIntervalSec=15min`.
- chrony installed in place of `systemd-timesyncd`, `chrony-wait.service` enabled.
- The `ufw` rules below. Default deny incoming, allow outgoing. The deploys add 8790 and 8791 (VPS only, on
  `tailscale0`); 443 stays closed until the VPN's direct ways in open.

  ```sh
  sudo ufw default deny incoming && sudo ufw default allow outgoing
  sudo ufw allow in on tailscale0 to any port 22 proto tcp comment 'SSH via Tailscale'
  for n in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fe80::/10 fd00::/8; do
    sudo ufw allow from $n to any port 22 proto tcp comment 'SSH from local network'
    sudo ufw allow from $n to any port 5353 proto udp comment 'mDNS from local network'
  done
  sudo ufw allow 41641/udp comment 'Tailscale direct connections'
  for n in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do
    sudo ufw allow proto udp from $n port 1900 to any port 51900 comment 'UPnP SSDP replies (pi-vpn)'
  done
  sudo ufw enable
  ```

  Check against `sudo ufw status verbose` on the other Pi.
- Tailscale (and its apt repo), Cloudflare's apt repo for cloudflared. **Disable key expiry** for the Pi in the
  Tailscale admin console (Machines → … → Disable key expiry), or it drops off the tailnet after about 6 months
  and the bot loses that relay. `pi`, the VPS and the desktop have it disabled; the Mac's key expires 2027-04-30.
- Saved Wi-Fi connections in NetworkManager: `sudo nmcli con add type wifi con-name <name> ssid '<SSID>'
  wifi-sec.key-mgmt wpa-psk ipv4.route-metric 600 ipv6.route-metric 600`, then type the password in
  `sudo nmtui` (Edit a connection), never on a command line. Route metric 600 keeps Ethernet (100) first.
- **DNS stays Tailscale's** (on `pi` since 2026-11-23): `/etc/NetworkManager/conf.d/90-dns-none.conf` with `[main]`
  and `dns=none`, then `sudo systemctl reload NetworkManager`, so NetworkManager never rewrites `/etc/resolv.conf`
  to the router when a link reconnects. alert-agent and feed-capture are fenced off the LAN and can only use
  `100.100.100.100`. If it ever happens anyway, `pi-health` posts it, and
  `sudo tailscale set --accept-dns=false && sudo tailscale set --accept-dns=true` puts it back.
- Packages: `git`, `rsync`, `curl`, `python3-venv`, `miniupnpc`. `rpi-clone` in `/usr/local/sbin`.
- `net-watchdog` (+ service and timer) and `clone-spare`, installed by hand from `pmus-relay/deploy/pi/`, and
  `/etc/clone-spare.conf` with this Pi's spare drive id (`SPARE_ID=97879b36` here).
- `net-watchdog`'s Tailscale peers: by default it `tailscale ping`s `sports-trader-vps` and `gamer1` (the
  desktop), and any one answering counts as Tailscale working. Nothing to change while the VPS answers; a peer
  that is off only costs a 5 s timeout. Once the two Pis are at different sites, give each the other as a second
  peer, so a VPS outage alone never looks like a dead network:
  `sudo systemctl edit net-watchdog.service` and add
  `[Service]` / `Environment="NETWD_TS_PEERS=sports-trader-vps pi2"` (`pi` on pi2). No code change: the
  script already reads `NETWD_TS_PEERS`, and `clone-spare` copies the drop-in with `/etc/systemd/system`.
- **Open decision: passwordless sudo.** `/etc/sudoers.d/010-byron-setup` (on `pi`) lets `byron` sudo without a
  password. It was added for the setup and meant to go, but every `deploy.sh` runs `ssh <pi> 'sudo …'` with no
  terminal, so the deploys depend on it. Either keep it on purpose and add it to pi2 (then anyone holding one of
  the SSH keys is root, and the desktop's key has no passphrase), or remove it and change the deploys to
  `ssh -t` and type the password.
- alert-agent's user `agent`, Claude Code installed and logged in as that user, its GitHub token and VPS pull key,
  `/etc/alert-agent/env` (steps in its README).
- changelog-watch's `/etc/changelog-watch/discord-webhook` (steps in its README).
- The VPN's prerequisites, tunnel and settings (pi-vpn README, "A new Pi").

## This folder and the second machine

This folder is a git repo of its own (GitHub `Edsdover/pi`). It holds only this README, `sync.sh` and its
`.gitignore`, which leaves out every subfolder, so each repo above stays separate. This folder plus `sports-trader`
beside it are everything the bot and the Pis are built from. The other folders in `KalshiTrader\` hold analysis
data and retired work, and nothing runs from them.

The owner works from the Windows desktop and from the Mac laptop. From early 2027 that is the laptop only, while
travelling. GitHub is the only thing that moves code between the two machines. **Before leaving one machine, and
when starting on the other**, run this from this folder (on Windows, in Git Bash):

```sh
sh sync.sh status
```

It prints one line per repo, `sports-trader` included. A line that is not `ok` names what exists only on this
machine: uncommitted or untracked files, commits on no GitHub branch, a stash, a half-finished merge, or a worktree
(with its own uncommitted files, which the main folder can't see). It also names what this machine hasn't pulled
from GitHub. Push or pull until every line reads `ok`. Git-ignored files (secrets, data, venvs) are machine-only on
purpose and are not checked.

**A new machine** (the same layout: `~/code/KalshiTrader/{pi,sports-trader}` on the Mac,
`C:\Users\Byron\code\KalshiTrader\...` on the desktop):

1. `git clone https://Edsdover@github.com/Edsdover/pi.git <that path>/pi`, then `sh sync.sh clone` in it. That
   clones the rest, sets `pull.ff only` in each repo (a divergent pull refuses instead of starting a merge), and
   turns on `sports-trader`'s pre-push tests.
2. Each repo's venv, built in place as its README says. A venv records its own path, so it never moves between
   machines or folders.
3. **Secrets, by hand, never through GitHub.** Use a password manager or `scp` over Tailscale, and copy only what
   this machine will use:
   - `sports-trader`: `.env`, `private_key.pem`, `data/dashboard_secret`;
   - `feed-relay/.env`, `alert-agent/env`. Nothing needs `pmus-relay/.env` off the Pi: the desktop's standby relay
     retired on 2026-11-23;
   - SSH: each machine uses its own key. The Pis already accept both the desktop's and the Mac's. The VPS
     (`trader@51.120.122.61`) must accept the machine's key too, and `~/.ssh/config` needs `pi`, `pi-local`
     (later `pi2`) and the VPS.
4. **Claude Code's memory** is not in any repo. It lives in `~/.claude/projects/<the repo's path, with every
   \ / : turned into ->/memory/` (on the desktop: `C--Users-Byron-code-KalshiTrader-sports-trader`). When the
   work moves to the other machine for good, copy each repo's memory folder across and rename it to that
   machine's path. Until then, memories written on one machine are missing on the other.
5. **Data is not synced.** The capture's history is on the Pis (`feed-capture/tools/pull.sh`). VPS logs are pulled
   when needed (sports-trader CLAUDE.md, "Deploying to the VPS").

**On the laptop's first sync:** its old clones predate this layout. Check each for its own unpushed work before
cloning fresh (`git status` and `git log --branches --not --remotes --oneline` in each), because it has committed
on its own before.

## Secrets on the Pi

All root-only (or readable by the one service user). The spare boot drive holds a copy of every one of them.

| Where | What |
|---|---|
| `/opt/pmus-relay/.env` | PM US API key and secret, the relay's bearer token, live/dry mode, dead-man settings |
| `/etc/feed-relay/env` | Relay token, bind address, feed list, SX Bet API key |
| `/etc/alert-agent/`, `/home/agent/` | Discord bot token, webhook ids, Claude subscription login, GitHub token, VPS pull key |
| `/etc/changelog-watch/discord-webhook` | Discord webhook URL |
| `/etc/pi-health/discord-webhook`, `/etc/pi-health/healthchecks-url` | The #info webhook URL; an optional Healthchecks.io ping URL |
| `/etc/pi-vpn/`, `/etc/cloudflared/`, `/etc/hysteria/` | VPN secrets, DuckDNS token, tunnel credentials, Hysteria key |
| `/etc/NetworkManager/system-connections/` | Wi-Fi passwords |
| `/var/lib/tailscale/`, `/etc/ssh/ssh_host_*` | The Pi's Tailscale identity and SSH host keys |

## Spare boot drive

The USB drive is a clone of the SD card, refreshed by hand with `sudo clone-spare` after every change to the Pi
(a deploy, a VPN change, a kernel option). `sudo clone-spare --verify` says whether it is still current. Never on
a timer: an automatic clone would copy a quietly broken card onto the backup. The pmus-relay README has the details.

- A stale spare is dangerous: it boots healthy with old settings, and the bot fails over to it.
- It holds every secret above. Store it like a key, and rotate everything if it is lost.
- **Never run the main card and the spare at once, and never use a clone of this card as the second Pi.** They
  share one Tailscale identity, one Discord bot, one set of relay tokens and SSH host keys.

## Two Pis

A second Pi joins at another location, so that either can cover for the other. This Pi (`pi`) goes to
California; the second (`pi2`) stays here, on the desktop's network. Until this one moves, both sit on the same
home line, so a home outage still takes out both. The second Pi runs the same setup with its own identity and a
few settings changed. It must be a fresh install, not a clone of this card (see above).

### What each service does on each Pi

| Service | `pi` (California) | `pi2` (here) |
|---|---|---|
| `pmus-relay` | Primary relay, `PMUS_RELAY_URL` | Backup relay, `PMUS_RELAY_BACKUP_URL`, taking the desktop's slot; the desktop's relay retires. The bot heartbeats both, writes through one, and tells each its role, so the standby's dead-man switch holds fire (`sports-trader/docs/PMUS_RELAY_SPEC.md` §12). Its own PM US key and token |
| `feed-relay` | Runs | Runs all the time too; the bot reads both and keeps the first copy of each state (its SPEC §4a). `FEED_RELAY_POLL_PHASE=0.5` puts its polls between the other's |
| `feed-capture` | Runs | Runs (its README, "Two Pis") |
| `pi-health` | Runs | Runs, from the first day: posts to #info only when a problem starts, independent of alert-agent |
| `alert-agent` + `changelog-watch` | Run | Installed and kept current, stopped and disabled. One Discord bot: two running agents would both answer every alert. See "Moving alert-agent" |
| `pi-vpn` | Its own exit | Its own exit, tunnel, hostname, DuckDNS name and secrets, entries named `Pi2-…`. Clients import both (pi-vpn README, "Two Pis") |
| `net-watchdog`, `clone-spare`, the setup in "Set up by hand" | Same | Same |

### What differs per Pi

- Hostname (`pi2`), which sets its Tailscale MagicDNS name; a new Tailscale login and address; a `Host pi2` entry
  in the desktop's `~/.ssh/config`.
- Its own PM US key, its own pmus-relay and feed-relay tokens, and the matching entries in the bot's config.
- Its own spare drive: `/etc/clone-spare.conf` and feed-capture's `--spare-id`.
- Its site's Wi-Fi connection and router.
- `net-watchdog`'s second Tailscale peer: the other Pi, once they are at different sites.
- The VPN's tunnel, hostname, `NAME`, DuckDNS name, and `UP_MBIT` measured on its own line.

### Bring-up order

1. Install Raspberry Pi OS (Debian 13) on an endurance card (SanDisk Max Endurance or Samsung PRO Endurance),
   hostname `pi2`, both SSH keys (Imager settings in "Set up by hand"). Join the tailnet and **disable its key
   expiry**. Add `Host pi2` on the desktop and the Mac. Note the round trip to the VPS.
2. Redo everything in "Set up by hand" above, except the 8790/8791 rules (the deploys add them). Then
   `PI_HEALTH_HOST=pi2 sh deploy.sh` and the #info webhook in `/etc/pi-health/discord-webhook`, so everything after
   this step is watched.
3. Check from its address: PM US geogate, NBB and LNB (feed-relay SPEC §9.2), feed-capture's `reachability.py`.
4. pmus-relay, with the owner's OK at each step. The desktop keeps the bot's backup slot until the last step:
   1. `PMUS_RELAY_HOST=pi2 sh deploy.sh --firewall=100.119.195.5` writes a dry `.env` with no key.
   2. Give it a new PM US key of its own, `--start` it, and check `/healthz` from the VPS while it is dry.
   3. Switch it to live with the dead-man on at 300 s, and run the $0.05 place-and-cancel from it
      (PMUS_RELAY_SPEC §5).
   4. Only then point the bot's `PMUS_RELAY_BACKUP_URL`/`TOKEN` at it, with `PMUS_RELAY_BACKUP_NAME=pi2` so its
      alerts name it (a bot deploy). **Never put a dry relay in a bot slot:** a dry relay answers 200 without
      placing anything, so a failover to it quietly stops PM US trading.
   5. At a quiet time, stop `pi`'s relay: expect a failover to `pi2`, then a fail-back 5 minutes after it is
      started again (§12.10 step 3). Then the desktop's relay can stop, and its key can be revoked.
5. feed-relay: `FEED_RELAY_HOST=pi2 sh deploy.sh --firewall=100.119.195.5` (no `--start`), then the SX Bet key in
   its `/etc/feed-relay/env`. Prove it with a short supervised run (start, `/healthz` from the VPS, stop). In the
   bot, add pi2 under `relay.pis` in `config/sources.yaml` with a token variable of its own (e.g.
   `token_env: FEED_RELAY_PI2_TOKEN`) and pi2's token in the VPS `.env`. Leave it stopped while both Pis are here
   (below).
6. feed-capture (its README, "Before it starts"), each step run from the feed-capture repo on the desktop:
   1. Reachability from pi2's address, with feed-relay's venv: `scp tools/reachability.py endpoints.json pi2:/tmp/`,
      then `ssh pi2 'PYTHONDONTWRITEBYTECODE=1 nice -n 15 /opt/feed-relay/.venv/bin/python -I /tmp/reachability.py
      /tmp/endpoints.json; rm -f /tmp/reachability.py /tmp/endpoints.json'`. Every feed must answer, Polymarket Gamma
      and its sports WebSocket especially; a blocked one goes back to the owner.
   2. Install without `--start`, with pi2's own spare id: `FEED_CAPTURE_HOST=pi2 sh deploy.sh --spare-id=<8 hex>`
      (the first 8 hex digits of the spare's PARTUUID, as in its `/etc/clone-spare.conf`; owner's OK). pmus-relay on
      pi2 must already carry the on-Pi timing probe (any pmus-relay from `6a1eaeb` on).
   3. The one-day measurement, after the move (below): `ssh pi2 'sudo systemd-run --unit=feed-capture-measure
      --collect /opt/feed-capture/tools/measure/measure.sh 24'`. A day later, before any reboot (the samples are on
      tmpfs), copy `samples.tsv` and the relay's `on-pi ms` lines off and run `tools/measure/analyze.py` on them.
      **Stop and report if the on hours' p95 is more than 10 ms over the off hours'.** `pi` measured -0.03 ms,
      2.4% of a core, 133 MiB at peak.
   4. Keep the caps (CPUQuota=25%, MemoryMax=300M) unless pi2's numbers need others; then `FEED_CAPTURE_HOST=pi2 sh
      deploy.sh --start` (owner's OK): the capture full-time, and the weekly copy to its spare each Sunday.
   5. Alerts are pi-health's once the capture is enabled; leave alert-agent's `FEED_CAPTURE_STATUS` unset. Pull its
      data with `sh tools/pull.sh pi2`, into its own folder: the review never mixes the two Pis' timings.
7. `CHANGELOG_WATCH_HOST=pi2 sh deploy.sh`, then alert-agent's setup from its README and
   `ALERT_AGENT_HOST=pi2 sh deploy.sh`, both **without** `--start`, the webhook and env in place.
8. The VPN: `PI_VPN_HOST=pi2 sh deploy.sh`, then the pi-vpn README's "A new Pi".
9. Prove the standby once: move alert-agent to `pi2` and back (below). A standby that has never run fails on the
   day it is needed.
10. Clone its spare drive, then `sudo clone-spare --verify`.
11. Add its normal ranges to the table below once it has run a day.

### While both Pis are here (pi2's arrival to `pi`'s move, about 2026-12-17)

For about two weeks both Pis share one home line and one public IP. What that changes:

- **feed-relay and feed-capture stay stopped on pi2.** Two copies from one address only double each site's polls
  from that address (three for feed-capture's feeds while the desktop recorder still runs), and add no cover:
  one home outage takes out both Pis, and feed-relay feeds no trading yet (every league is `shadow` in the bot).
  Both are installed and proven on pi2, and start there **the day `pi` is unplugged**, so its rows never stop
  arriving during the move: `ssh pi2 'sudo systemctl enable --now feed-relay feed-capture'` (feed-capture after
  its measurement). `FEED_RELAY_POLL_PHASE=0.5` comes after the move too.
- **pmus-relay runs on pi2 from the start**, as the bot's backup. Relays poll nothing: the standby only takes the
  bot's heartbeats. It covers a failure of `pi` itself, and it carries the orders while `pi` travels.
- **The desktop recorder retires after `pi`'s Sunday read, 2026-11-29**, if it is clean (owner 2026-11-24; the
  sports-trader ROADMAP checkpoint), not after 7 days on both Pis. pi2's capture starts on moving day, as below.
- **VPN:** only pi2 maps external 443 on this router, and only pi2 sets `UP_MBIT`: two Pis each shaping one uplink
  to just under its rate would let the router queue again. `pi` keeps `UP_MBIT` empty until it is measured in SF.
- **On the LAN:** a DHCP reservation for each Pi, and `ssh pi2-local` (`pi2.local`) beside `pi-local`.
- **Both get the DNS fix** in "Set up by hand", or a router blip can cut fenced services off DNS again.

Moving day for `pi`:

1. Move alert-agent to pi2 first (below), so the agent is not dark while `pi` travels.
2. Start feed-relay (and feed-capture, if measured) on pi2.
3. Just before: `sudo clone-spare --verify` (re-clone if it is stale), then shut down with `sudo poweroff` (the
   one time it is right: someone is there to unplug it). Unplug `pi`. The bot fails over to pi2's relay within
   about 90 s (3 missed beats). `pi` keeps its Tailscale address, so nothing in the bot changes. Take the USB
   reader with the spare out for the trip and pack it separately; it holds every secret.
4. In SF, put the USB reader back in a blue USB 3 port, plug in Ethernet, then power. Everything after this is
   remote over `ssh pi`. Check the Wi-Fi backup joined: `nmcli -f NAME,DEVICE con show --active` should list
   `sf-wifi` on `wlan0` (if not, the saved password is wrong: fix it in `sudo nmtui`). Then run the $0.05 place-and-cancel from `pi` (PMUS_RELAY_SPEC §12.9): California is not verified
   for this account. If it is refused, the bot marks `pi` unusable and pi2 carries; then make pi2 the primary.
5. **Which Pi is primary** is the bot's config (`PMUS_RELAY_URL` primary, `PMUS_RELAY_BACKUP_URL` backup), not
   speed. Compare both legs of an order for each Pi: VPS to Pi (`tailscale ping` from the VPS, or `/healthz` timed)
   and Pi to PM US: `sudo /opt/pi-health/pi-health --latency` on each Pi prints both, against its 7-day normal
   (and pi-health posts if either slows down for 30 minutes). If pi2 is clearly faster, or California is refused, swap the two in the VPS `.env` (a bot deploy).
6. The bot fails back to `pi` after 5 healthy minutes. Then the VPN moving-day steps for `pi` (pi-vpn README), and
   `FEED_RELAY_POLL_PHASE=0.5` on pi2.

### Moving alert-agent

alert-agent and changelog-watch always move together, by hand. Not automatically: a Pi that looks dark from the
other may still be running (a broken link between them, not a dead Pi), and then both would answer every alert.
While the agent is down, the bot's alerts still reach #critical; only the investigation is missing.

Planned, both Pis up (wait until no run is in progress: `pgrep -u agent -x claude` prints nothing):

```sh
ssh pi  'sudo systemctl disable --now alert-agent changelog-watch.timer'
ssh pi2 'sudo systemctl enable --now alert-agent changelog-watch.timer'
```

When one Pi is dark for long enough that you want the agent back: run the second line on the Pi that is up. Then,
**as soon as the dark Pi is reachable again**, before anything else, stop it there:
`ssh <that Pi> 'sudo systemctl disable --now alert-agent changelog-watch.timer'`. Until then it starts both on
boot, and the two agents answer every alert twice. The Pi that took over starts changelog-watch from an empty
state: its first run is a baseline, so changes published while the other was dark are not reported.

## Tested on `pi`

Done for real on the hardware, 2026-10-31 to 2026-11-04, so they need not be re-proven unless the setup behind
them changes. Repeat the relevant ones on pi2.

| Test | Result |
|---|---|
| Reboot, and two hard power cuts | Came back on its own; relay up after the clock synced |
| Network missing at boot for 25 minutes | Relay waited for the clock, then started; nothing else needed |
| Main card pulled | Booted the spare from USB on its own (81 s), everything ran |
| Hard power cut while running on the spare | Spare's filesystem check clean; main card back in booted the main card |
| Cold boot with no network, and cable pulled while running | `net-watchdog` rebooted it after 15 minutes both times (the second only after the 2026-11-03 fix to active probes) |
| Wi-Fi only, then the cable back | Stayed up on Wi-Fi; went back to Ethernet, Tailscale back to a direct path |
| Relay failover and fail-back between `pi` and the desktop (2026-11-01) | Bot failed over and back; neither dead-man switch fired |
| Memory caps (2026-11-04) | Every `MemoryMax` checked against real use after `cgroup_enable=memory` |

## Performance checks

Run these after deploying a change to one of the repos, or whenever the Pi or the network seems off. Compare
against the normal ranges below. Measure rates over a known window: the kernel's lifetime counters (`nstat -a`)
pile up over the uptime and mean little on their own.

### Normal ranges

Measured 2026-11-22. Update them when the Pi's workload changes.

| Measure | Normal | Investigate |
|---|---|---|
| Established TCP connections (whole Pi) | 8–25 | > 50 |
| TIME-WAIT (whole Pi) | 0–15 | > 100 |
| SYN-SENT (half-open) at any moment | 0–2 | > 10 in several snapshots in a row |
| New outbound connections per minute | ~13, ~60 with feed-capture running | > 300 |
| SYN retransmits per minute | 0 on a healthy network | > 30 while the network is healthy |
| CLOSE-WAIT per service | 0–6 | growing hour after hour |
| Memory: feed-relay / pmus-relay / alert-agent / feed-capture | ~60 MB / ~40 MB / 450–650 MB / ~70 MB (peak 133 MB, 2026-11-23) | climbing between checks |

### Network load: snapshot plus a 60 s sample

```sh
ssh pi 'bash -s' <<'EOF'
echo "== TCP states $(date '+%F %T')"
ss -tanH | awk '{print $1}' | sort | uniq -c | sort -rn
echo "== TCP sockets per service"
sudo ss -tanpH | grep -oE '"[^"]+",pid=[0-9]+' | sort -u | cut -d= -f2 | while read pid; do
  printf "%4s %s\n" "$(sudo ss -tanpH | grep -c "pid=$pid,")" "$(ps -o unit= -p $pid)"; done | sort -rn
echo "== half-open right now"
sudo ss -tanpH state syn-sent
echo "== 60 s rates"
nstat -n >/dev/null; sleep 60
nstat 2>/dev/null | awk '/TcpActiveOpens|TcpAttemptFails|TcpExtTCPSynRetrans|TcpExtTW |TcpEstabResets/{printf "%-22s %s\n",$1,$2}'
EOF
```

`TcpActiveOpens` = new outbound connections, `TcpExtTCPSynRetrans` = retried connection attempts, `TcpExtTW` =
connections that ended in TIME-WAIT. A counter missing from the output was 0. feed-capture's sockets don't show
in the per-service list (its sandboxing hides them from `ss -p`); see them with
`sudo lsof -nP -a -p $(systemctl show -p MainPID --value feed-capture) -i`.

To find out who is making half-open connections, sample for 2 minutes:

```sh
ssh pi 'for i in $(seq 600); do sudo ss -tanpH state syn-sent; sleep 0.2; done | awk "{print \$5, \$6}" | sed -E "s/:[0-9]+ / /; s/,fd=[0-9]+//g" | sort | uniq -c | sort -rn | head -15'
```

### The Pi or the network?

If unrelated services fail in the same minutes, the cause is on the shared path (router or ISP), not one
service. This charts failures per 10 minutes across the services:

```sh
ssh pi 'journalctl --since -24h -o short-iso -q --no-pager -u tailscaled -u cloudflared -u feed-relay -u alert-agent -u feed-capture \
  | grep -E "deadline exceeded|no recent network|ConnectTimeout|name resolution|i/o timeout|UDP is blocked" \
  | cut -c1-15 | sort | uniq -c | awk "{printf \"%s0 %4d \", \$2, \$1; for(i=0;i<\$1/5;i++) printf \"#\"; print \"\"}"'
```

Packet loss check: `ssh pi 'ping -c20 -i0.5 -q 192.168.1.1; ping -c20 -i0.5 -q 1.1.1.1'`. Loss to the router
points at the LAN or the router. Loss only to 1.1.1.1 points at the ISP.

On the desktop (Windows), use `netstat -s -n -p tcp`. Without `-n`, netstat looks up every address's name and
can hang for minutes.

### After a deploy

Set `u=` to the service you deployed. Run right after the deploy, again after ~10 minutes, and once the next day.

```sh
ssh pi 'bash -s' <<'EOF'
u=feed-relay            # feed-relay | pmus-relay | alert-agent | feed-capture
echo "== $u"
printf "active=%s  revision=%s\n" "$(systemctl is-active $u)" "$(cat /opt/$u/REVISION 2>/dev/null || echo none)"
systemctl show $u -p NRestarts -p ActiveEnterTimestamp -p MemoryCurrent -p MemoryPeak -p CPUUsageNSec
echo "log lines last 10 min: $(journalctl -u $u --since -10min -q --no-pager | wc -l)"
journalctl -u $u --since -10min -q --no-pager -p warning | tail -15
pid=$(systemctl show -p MainPID --value $u)
echo "== its TCP sockets"; sudo ss -tanpH | grep "pid=$pid," | awk '{print $1}' | sort | uniq -c
echo "== whole-Pi 60 s rates"; nstat -n >/dev/null; sleep 60
nstat 2>/dev/null | awk '/TcpActiveOpens|TcpAttemptFails|TcpExtTCPSynRetrans|TcpExtTW /{printf "%-22s %s\n",$1,$2}'
EOF
```

What to look for:
1. **The right revision is running:** `active`, `revision` matches the commit you deployed, `NRestarts=0`.
   Every repo's deploy writes it (pmus-relay since 2026-11-22).
2. **No crash loop:** `NRestarts` is still 0 at the 10-minute check. feed-relay and pmus-relay restart forever
   without systemd giving up, so this counter is the only sign.
3. **Memory and CPU are flat:** `MemoryCurrent` stays in the normal range. `CPUUsageNSec` is cumulative
   nanoseconds: the difference between two readings 10 minutes apart, divided by 6×10¹¹, is the share of one core.
4. **Logs are quiet:** a warning repeating every few seconds means a retry loop.
5. **Network load is unchanged:** the 60 s rates are in the normal range. If they jumped after the deploy while
   the network is healthy, roll back: the previous copy is at `/opt/<repo>.old`, or redeploy the previous commit.
6. **pmus-relay:** heartbeats keep arriving (`journalctl -u pmus-relay --since -5min | grep -c heartbeat` ≈ 10)
   and the next order returns `200 OK`.
7. **feed-relay:** every collector reports ok at `http://100.67.30.77:8791/healthz` (reachable from the VPS only).
