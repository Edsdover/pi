# The Pi

An overview of the Raspberry Pis: what they are for, the machine, what runs on it, where each piece comes from,
and how the second Pi (`pi2`) matches the first (`pi`). Add to it as services come and go. This folder is also
how a second machine gets the code: see [This folder and the second machine](#this-folder-and-the-second-machine).

## What it is for

The trading bot (`sports-trader`) runs on a VPS in Norway. Some things it needs can only be done from a US home
address, or are better done there, so the Pi does them:

- **Places Polymarket US orders.** PM US refuses order writes from the Norway VPS (geo-blocked since 2026-08-28).
  The Pi's `pmus-relay` signs and sends them from a US residential IP. This is the most important job on the Pi:
  it carries every PM US order. `pi` is the bot's primary relay and `pi2` its backup (see [Two Pis](#two-pis)).
- **Reads league feeds** that refuse the VPS or are faster from here (`feed-relay`), and serves them to the bot.
- **Records game state** from Kalshi, ESPN, NCAA and Polymarket for later analysis (`feed-capture`).
- **Watches for trouble:** a Claude Code agent answers the bot's Discord alerts (`alert-agent`), and the venues'
  API changelogs are checked twice a day (`changelog-watch`).
- **Travel VPN:** a VPN that exits from the home IP, for use abroad (`pi-vpn`).

The bot reaches the Pi over Tailscale. From outside the LAN, only Tailscale and the VPN (through an outbound
Cloudflare tunnel) reach it.

## The machine

This table is `pi`'s. pi2 is the same build; its own values are in [What differs per Pi](#what-differs-per-pi).

| | |
|---|---|
| Hardware / OS | Raspberry Pi 5, 4 GB, Debian 13 (trixie), Samsung PRO Endurance 32 GB SD card (29 GB usable). Hostname `pi` |
| Boot backup | A clone of the SD card on a SanDisk Ultra 64 GB in the USB reader, in a blue USB 3 port (disk id `97879b36`). Boot order SD → NVMe → USB, so it boots on its own if the card dies. See [Spare boot drive](#spare-boot-drive). The reader was replaced on 2026-11-28 (same model, Super Top SY-T18) after the old one lost the card on 2026-11-27 (`sda: detected capacity change ... to 0`). pi-health now posts when the spare drive goes missing; whether its contents are current is still `sudo clone-spare --verify` |
| SSH | `ssh pi` (over Tailscale, `pi.tailf0f0b7.ts.net`) or `ssh pi-local` (LAN, `pi.local`). User `byron`, keys only, no password login. Two keys are accepted: the desktop's (`~/.ssh/id_ed25519_pi`, comment `pi-homeserver`, no passphrase) and the Mac's. With the desktop off, the Mac is the only way in |
| Addresses | At home (Washington, near Portland): LAN `192.168.1.197` on eth0 (wlan0 `.198` also up as a backup). These change at every site; Tailscale `100.67.30.77` never does |
| DNS | Tailscale MagicDNS (`100.100.100.100`), which forwards to the router (`192.168.1.1` at home) |
| Firewall | `ufw`. Relay ports 8790/8791 are open only to the trading VPS (`100.119.195.5`) over Tailscale. SSH is open on Tailscale and the LAN. UDP 41641 is open for direct Tailscale connections. Full list in "Set up by hand" |
| Recovering on its own | Boots on power restore. The hardware watchdog reboots it after a 1-minute hang. `net-watchdog` reboots it after 15 minutes with no internet and no Tailscale. `wifi-keeper` brings the Wi-Fi backup back if NetworkManager gives up on it. Debian's security updates and cloudflared install unattended; nothing reboots for them. **Everything else is by hand**, the Raspberry Pi kernel, firmware and bootloader package and Tailscale included (see `unattended-upgrades` below) |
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

pmus-relay also holds three Pi-wide tools in `deploy/pi/`: `net-watchdog` and `wifi-keeper` (each + its timer) and `clone-spare`.

### Health: `pi-health`

`pi-health.timer`, from the `pi-health` repo, checks every 2 minutes that each service is actually working, not just
running: enabled units that are down, failed units (timer jobs included), crashes, bursts of error lines, DNS, the
clock, Tailscale, the SD card, the spare boot drive being attached, feed-capture's heartbeat and weekly copy, and both legs of an order: the round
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
| `NetworkManager` | Ethernet first (route metric 100); saved Wi-Fi carries traffic only when the cable is out (metric 600). `Google Wifi` (home) and `sf-wifi` (password verified on pi2 in SF, 2026-12-17) on both Pis; pi2 is the one that needs `sf-wifi`. On Wi-Fi alone the relay and the Cloudflare VPN path work; the direct VPN ways in, UPnP and `vpn-qos` assume eth0 |
| `unattended-upgrades` | Debian security updates, plus cloudflared from Cloudflare's apt repo. Nothing from the Raspberry Pi archive (kernel, firmware, `rpi-eeprom`) or from Tailscale's repo: those wait for a hand upgrade. At a quiet time, on one Pi at a time: `apt list --upgradable`, then `sudo apt-get -o Dpkg::Options::=--force-confold full-upgrade` and, if `/var/run/reboot-required` exists, `sudo reboot` (the relay is back in under a minute, inside the bot's 3-beat failover window: `pi`, 2026-11-28, 37 s), then `sudo clone-spare` (a new kernel makes the spare stale). The bootloader itself only changes with `sudo rpi-eeprom-update -a`; both Pis are on the 2026-05-11 one |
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
  only**, both keys (the desktop's `id_ed25519_pi.pub` and the Mac's), time zone `America/Los_Angeles`. No Wi-Fi
  (added later in NetworkManager). Imager remembers the last card's settings: check the hostname every time.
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
  and the bot loses that relay. `pi`, `pi2`, the VPS and the desktop have it disabled; the Mac's key expires
  2027-04-30.
- Saved Wi-Fi connections in NetworkManager: `sudo nmcli con add type wifi con-name <name> ssid '<SSID>'
  wifi-sec.key-mgmt wpa-psk ipv4.route-metric 600 ipv6.route-metric 600`, then type the password in
  `sudo nmtui` (Edit a connection), never on a command line: `ssh -t <pi> sudo nmtui` from a real terminal. Route
  metric 600 keeps Ethernet (100) first. A card written with no Wi-Fi in Imager starts with the radio off: first
  `sudo rfkill unblock wifi && sudo nmcli radio wifi on`.
- **DNS stays Tailscale's** (on `pi` since 2026-11-23): `/etc/NetworkManager/conf.d/90-dns-none.conf` with `[main]`
  and `dns=none`, then `sudo systemctl reload NetworkManager`, so NetworkManager never rewrites `/etc/resolv.conf`
  to the router when a link reconnects. alert-agent and feed-capture are fenced off the LAN and can only use
  `100.100.100.100`. If it ever happens anyway, `pi-health` posts it, and
  `sudo tailscale set --accept-dns=false && sudo tailscale set --accept-dns=true` puts it back.
  **The cost: the upstream is frozen to one site's router.** Tailscale forwards to the nameserver in
  `/etc/resolv.pre-tailscale-backup.conf`, saved when it was set up, and with `dns=none` nothing changes it when
  the Pi moves. At a new site DNS fails, chrony cannot reach a time server, and (the Pi has no battery clock) the
  clock is wherever it last stopped, so every TLS certificate looks not yet valid and Tailscale cannot log in. The
  Pi is then reachable only on the LAN. pi2 in SF, 2026-12-17: upstream still `192.168.1.1`, clock 18 days behind.
  The fix, over the LAN (`ssh <pi>-local`), with the new router's address:
  `sudo tailscale set --accept-dns=false; echo 'nameserver <router>' | sudo tee /etc/resolv.conf;
  sudo tailscale set --accept-dns=true; sudo systemctl restart chrony` (chrony steps the clock only in its first
  three updates, `makestep 1 3`, hence the restart). Tailscale comes back by itself, without a new login.
- Packages: `git`, `rsync`, `curl`, `python3-venv`, `miniupnpc`. `rpi-clone` in `/usr/local/sbin`.
- `net-watchdog` and `wifi-keeper` (each + service and timer) and `clone-spare`, installed by hand from
  `pmus-relay/deploy/pi/` (both Pis have `wifi-keeper` since 2026-12-10), and
  `/etc/clone-spare.conf` with this Pi's spare drive id (`SPARE_ID=97879b36` here).
- `net-watchdog`'s Tailscale peers: by default it `tailscale ping`s `sports-trader-vps` and `gamer1` (the
  desktop), and any one answering counts as Tailscale working. Nothing to change while the VPS answers; a peer
  that is off only costs a 5 s timeout. Once the two Pis are at different sites, give each the other as a second
  peer, so a VPS outage alone never looks like a dead network:
  `sudo systemctl edit net-watchdog.service` and add
  `[Service]` / `Environment="NETWD_TS_PEERS=sports-trader-vps pi2"` (`pi` on pi2). No code change: the
  script already reads `NETWD_TS_PEERS`, and `clone-spare` copies the drop-in with `/etc/systemd/system`.
- **Passwordless sudo, on purpose** (owner, 2026-11-28, both Pis): `/etc/sudoers.d/010-byron-setup` holds
  `byron ALL=(ALL) NOPASSWD:ALL`. Every `deploy.sh` runs `ssh <pi> 'sudo …'` with no terminal and depends on it.
  The cost: anyone holding one of the SSH keys is root, and the desktop's key has no passphrase. On a new card,
  sudo still asks for the Imager password, so add it from a real terminal (not Claude Code's `!`, which cannot
  answer a password prompt):
  `ssh -t <pi>-local "echo 'byron ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/010-byron-setup >/dev/null &&
  sudo chmod 440 /etc/sudoers.d/010-byron-setup && sudo visudo -cf /etc/sudoers.d/010-byron-setup"`.
- alert-agent's user `agent`, Claude Code installed and logged in as that user, its GitHub token and VPS pull key,
  `/etc/alert-agent/env` (steps in its README).
- changelog-watch's `/etc/changelog-watch/discord-webhook` (steps in its README).
- The VPN's prerequisites, tunnel and settings (pi-vpn README, "A new Pi").

## This folder and the second machine

This folder is a git repo of its own (GitHub `Edsdover/pi`). It holds only this README, `sync.sh` and its
`.gitignore`, which leaves out every subfolder, so each repo above stays separate. This folder plus `sports-trader`
beside it are everything the bot and the Pis are built from. The other folders in the desktop's `KalshiTrader\`
hold analysis data and retired work, and nothing runs from them.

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
purpose and are not checked. It exits 1 unless every line is `ok`.

**A new machine.** What matters is `pi` and `sports-trader` side by side; the folder above them differs:
`C:\Users\Byron\code\KalshiTrader\` on the desktop, `~/code/Trader/` on the Mac.

1. Clone this repo into `<that folder>/pi`, then run `sh sync.sh clone` in it. That clones the rest, sets
   `pull.ff only` in each repo (a divergent pull refuses instead of starting a merge), and turns on
   `sports-trader`'s pre-push tests. It clones each repo the same way this one was cloned, so pick the URL the
   machine can use:
   - the desktop: `https://Edsdover@github.com/Edsdover/pi.git` (keep `Edsdover@`: the Windows credential manager
     hangs without it);
   - the Mac: `git@github.com:Edsdover/pi.git`. It has no HTTPS credential for GitHub, so an HTTPS clone fails
     there.

   A clone that fails is named at the end and the script exits 1. Run `sh sync.sh status` afterwards anyway: every
   line should read `ok`.
2. Each repo's venv, built in place as its README says. A venv records its own path, so it never moves between
   machines or folders.
3. **Secrets, by hand, never through GitHub.** Use a password manager or `scp` over Tailscale, and copy only what
   this machine will use:
   - `sports-trader`: `.env`, `private_key.pem`, `data/dashboard_secret`;
   - `feed-relay/.env`, `alert-agent/env`. Nothing needs `pmus-relay/.env` off the Pis: the desktop's standby relay
     retired on 2026-11-23 and its PM US key was deleted on 2026-11-28;
   - SSH: each machine uses its own key. The Pis already accept both the desktop's and the Mac's. The VPS
     (`trader@51.120.122.61`) must accept the machine's key too, and `~/.ssh/config` needs `pi`, `pi2` and the VPS.
     `pi-local` and `pi2-local` (the Pis' LAN names) are optional: nothing uses them, and they matter only on the
     same LAN as that Pi with Tailscale down. The desktop has all five; the Mac has all but `pi-local`.
4. **Claude Code's memory** is not in any repo. It lives in `~/.claude/projects/<the repo's path, with every
   \ / : turned into ->/memory/` (on the desktop `C--Users-Byron-code-KalshiTrader-sports-trader`, on the Mac
   `-Users-<user>-code-Trader-sports-trader`). When the work moves to the other machine for good, copy each repo's
   memory folder across and rename it to that machine's path. Until then, memories written on one machine are
   missing on the other.
5. **Data is not synced.** The capture's history is on the Pis (`feed-capture/tools/pull.sh`). VPS logs are pulled
   when needed (sports-trader CLAUDE.md, "Deploying to the VPS").

**The Mac** was set up this way on 2026-12-15, in `~/code/Trader`. Any older clone on it predates this layout and
may hold commits of its own: check it for unpushed work (`git status` and
`git log --branches --not --remotes --oneline`) before deleting it.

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
| `/opt/apisports-capture/sports-trader/.env` (`pi` only, until about 2026-12-29) | The bot's API-Sports key, for a temporary capture, `apisports-capture.service` (sports-trader `docs/CANDIDATE_DATA_FEEDS.md` §10.3). Never on both Pis: the daily calls belong to the key |

None of it is encrypted: whoever has the card or the spare can read all of it. The cards hold no Kalshi key, and
the VPS pull key only runs `agent_pull.sh`, which reads bot logs and gives no shell. pi2's alert-agent env and SX
Bet key were copied from `pi`, so those tokens are the same on both Pis.

### If a card or a spare is lost

Most urgent first. Where a token is shared, put the new one on the other Pi too.

1. **Tailscale:** remove the machine in the admin console. This takes effect at once, and stops a copy of the card
   from joining the tailnet as that Pi, which the bot would trust as a relay. The bot fails over to the other Pi.
2. **PM US:** delete that Pi's API key. Each Pi has its own key.
3. **GitHub:** revoke the alert-agent token. It can push to `master` on `sports-trader`, `pmus-relay` and
   `changelog-watch`. Read the recent commits on each before the next deploy.
4. **Claude and Discord:** revoke the Claude login and reset the Discord bot token. Delete and remake the webhooks
   in the table above.
5. **VPS:** delete that Pi's line from `~/.ssh/authorized_keys` (`alert-agent` for `pi`, `alert-agent-pi2` for
   pi2).
6. **VPN:** delete that Pi's Cloudflare tunnel and regenerate its DuckDNS token. Make new VPN secrets and client
   files.
7. **SX Bet key, API-Sports key, relay tokens and Wi-Fi passwords:** replace them. Change a Wi-Fi password only if someone could
   get within range of that network.

Rebuild the Pi with "Bring-up order" below. A spare that wasn't lost can boot it, but it holds the old secrets,
so replace each of them.

## Spare boot drive

The USB drive is a clone of the SD card, refreshed by hand with `sudo clone-spare` after every change to the Pi
(a deploy, a VPN change, a kernel option). `sudo clone-spare --verify` says whether it is still current. Never on
a timer: an automatic clone would copy a quietly broken card onto the backup. The pmus-relay README has the details.

- A stale spare is dangerous: it boots healthy with old settings, and the bot fails over to it.
- **On `pi` until about 2026-12-29**, stop `apisports-capture` around the clone: it writes under `/opt`, which the
  verify compares. Once the capture is removed, clone again, or the spare keeps it and its key.
  `ssh -t pi "sudo systemctl stop apisports-capture; sudo clone-spare; sudo systemctl start apisports-capture"`
- It holds every secret above. Store it like a key, and rotate everything if it is lost.
- **Never run the main card and the spare at once, and never use a clone of this card as the second Pi.** They
  share one Tailscale identity, one Discord bot, one set of relay tokens and SSH host keys.

## Two Pis

Two Pis at two locations, so that either can cover for the other. `pi` stays at home (Washington, near Portland).
`pi2` (set up 2026-11-28) goes to San Francisco on 2026-12-16; until then both sit on the same home line, so a
home outage still takes out both. pi2 runs the same setup with its own identity and a few settings changed. It is a
fresh install, not a clone of `pi`'s card (see above).

### What each service does on each Pi

| Service | `pi` (home) | `pi2` (leaves for San Francisco 2026-12-16) |
|---|---|---|
| `pmus-relay` | Primary relay: `PMUS_RELAY_URL`, `PMUS_RELAY_NAME=pi` | Backup relay since 2026-11-28: `PMUS_RELAY_BACKUP_URL`, `PMUS_RELAY_BACKUP_NAME=pi2` (it took the retired desktop's slot). The bot heartbeats both, writes through one, and tells each its role, so the standby's dead-man switch holds fire (`sports-trader/docs/PMUS_RELAY_SPEC.md` §12). Its own PM US key and token |
| `feed-relay` | Runs | Runs since 2026-12-17 (in SF), with `FEED_RELAY_POLL_PHASE=0.5` in its `/etc/feed-relay/env` so its polls fall between `pi`'s. The bot reads it (`FEED_RELAY_PI2_TOKEN` in the VPS `.env`) since 2026-12-17. The bot reads both and keeps the first copy of each state (its SPEC §4a) |
| `feed-capture` | Runs | Runs since 2026-12-18 22:06 UTC, after its one-day measurement in SF passed (its README, "Before it starts") |
| `pi-health` | Runs | Runs (since 2026-11-28): posts to #info only when a problem starts, independent of alert-agent |
| `alert-agent` + `changelog-watch` | Run | Installed (Bring-up step 7) and kept current, stopped and disabled. One Discord bot: two running agents would both answer every alert. See "Moving alert-agent" |
| `pi-vpn` | Its own exit. Today only the Cloudflare entries: 443 closed in `ufw`, `UP_MBIT` empty, `vpn-upnp` off. If the direct ways in are opened at home, they open on `pi` (pi-vpn README, moving-day checklist steps 1–9, on the home router) | Its own exit (Bring-up step 8), tunnel, hostname, DuckDNS name and secrets, entries named `Pi2-…`. Clients import both (pi-vpn README, "Two Pis") |
| `net-watchdog`, `wifi-keeper`, `clone-spare`, the setup in "Set up by hand" | Same | Same |

### What differs per Pi

| | `pi` | `pi2` |
|---|---|---|
| Hostname, Tailscale | `pi`, `100.67.30.77` | `pi2`, `100.89.126.33` (`pi2.tailf0f0b7.ts.net`). `Host pi2` and `pi2-local` on the desktop and the Mac |
| Card | Samsung PRO Endurance 32 GB | SanDisk Max Endurance 32 GB |
| Spare drive | SanDisk Ultra 64 GB, `SPARE_ID=97879b36` | SanDisk Ultra 32 GB, `SPARE_ID=f15fdaff` since its `-f` clone on 2026-11-28 (`/etc/clone-spare.conf` and `/etc/feed-capture/copy.conf`; pass it as feed-capture's `--spare-id`) |
| LAN | Home: `.197` eth0, `.198` wlan0 | Home: `.155` eth0, `.156` wlan0; SF (`10.0.0.0/24`, router `10.0.0.1`): `.238` eth0, `.239` wlan0 |
| Wi-Fi | `Google Wifi` (and `sf-wifi`, no longer needed) | `Google Wifi` and `sf-wifi` (joined in SF 2026-12-17) |
| PM US key, relay tokens | Its own | Its own, and the matching entries in the bot's config |
| `net-watchdog`'s second peer | `pi2` (since 2026-12-17, drop-in `net-watchdog.service.d/override.conf`) | `pi`, likewise |
| VPN | Tunnel `pi-static`, `static.edwindover.com`, `NAME=Pi`, its DuckDNS name; `UP_MBIT` to measure at home if the direct ways in open | Tunnel `pi2-static`, `static2.edwindover.com`, `NAME=Pi2`; `UP_MBIT=150` (SF, 2026-12-18); no DuckDNS name (the SF gateway is the landlord's: no direct ways in) |

### Bring-up order

How pi2 was built, and how any new Pi is built (pi2's values in parentheses). Steps 1–5, 6.1–6.2 and 7–11 were done
on pi2 on 2026-11-28 and 29; 6.3–6.4 in SF on 2026-12-17 and 18.

1. ✅ Install Raspberry Pi OS (Debian 13) on an endurance card (SanDisk Max Endurance or Samsung PRO Endurance),
   its hostname (`pi2`), both SSH keys (Imager settings in "Set up by hand"). Join the tailnet and **disable its
   key expiry**. Add `Host <name>` and `<name>-local` on the desktop and the Mac.
   Note the round trip to the VPS (pi2: 187 ms, direct).
2. ✅ Redo everything in "Set up by hand" above, except the 8790/8791 rules (the deploys add them). Then
   `PI_HEALTH_HOST=pi2 sh deploy.sh` and the #info webhook in `/etc/pi-health/discord-webhook`, so everything after
   this step is watched.
3. ✅ Check from its address: the PM US API answers, NBB and LNB answer (feed-relay SPEC §9.2), and feed-capture's
   `reachability.py`: `scp tools/reachability.py endpoints.json pi2:/tmp/`, then on the Pi a throwaway venv in
   `/tmp` (tmpfs) with `httpx` and `websockets`, `PYTHONDONTWRITEBYTECODE=1 nice -n 15 /tmp/rv/bin/python -I
   /tmp/reachability.py /tmp/endpoints.json`, then delete all three. Every feed must answer, Polymarket Gamma and
   its sports WebSocket especially; a blocked one goes back to the owner. **Repeat at every new address.**
4. ✅ pmus-relay, with the owner's OK at each step:
   1. `PMUS_RELAY_HOST=pi2 sh deploy.sh --firewall=100.119.195.5` writes a dry `.env` with no key.
   2. The owner makes a new PM US key for it and types it into `/opt/pmus-relay/.env` (`ssh -t pi2 sudo nano
      /opt/pmus-relay/.env`). `--start` it, check `/healthz` from the VPS (it needs the relay's token), and prove the
      key with one signed `GET /v1/account/balances`.
   3. Switch it to live with the dead-man on at 300 s, and run the $0.05 place-and-cancel through it from the VPS
      (below).
   4. Only then point the bot's `PMUS_RELAY_BACKUP_URL`/`TOKEN` at it, with `PMUS_RELAY_BACKUP_NAME=pi2` so its
      alerts name it (VPS `.env`, then `sudo systemctl restart sports-trader`). **Never put a dry relay in a bot
      slot:** a dry relay answers 200 without placing anything, so a failover to it quietly stops PM US trading.
   5. At a quiet time, stop `pi`'s relay: expect a failover to `pi2`, then a fail-back 5 minutes after it is
      started again (§12.10 step 3). Done 2026-11-28 (see "Tested").
5. ✅ feed-relay: `FEED_RELAY_HOST=pi2 sh deploy.sh --firewall=100.119.195.5` (no `--start`), then the SX Bet key
   in its `/etc/feed-relay/env` and `sxbet` in its `FEED_RELAY_FEEDS` (pi2: `pi`'s read-only key, copied). Prove it with a short supervised run (start, `/healthz` from the VPS, stop). In the
   bot, add pi2 under `relay.pis` in `config/sources.yaml` with a token variable of its own (e.g.
   `token_env: FEED_RELAY_PI2_TOKEN`; in sports-trader since `95d01185`). Leave it stopped until it is in SF, and
   its token out of the VPS `.env` until then: with the variable unset the bot skips that Pi with one startup
   warning, so a stopped Pi never alerts.
6. feed-capture (its README, "Before it starts"), each step run from the feed-capture repo on the desktop:
   1. ✅ Reachability from its address (step 3); for pi2, again from SF.
   2. ✅ Install without `--start`, with its own spare id: `FEED_CAPTURE_HOST=pi2 sh deploy.sh --spare-id=<8 hex>`
      (owner's OK). The id is the first 8 hex digits of the spare's PARTUUID, as in its `/etc/clone-spare.conf`
      (pi2: `f15fdaff`). pmus-relay on the Pi must already carry the on-Pi timing probe (any pmus-relay from `6a1eaeb`
      on).
   3. ✅ The one-day measurement, once it is at its own site (for pi2, in SF): `ssh pi2 'sudo systemd-run
      --unit=feed-capture-measure --collect /opt/feed-capture/tools/measure/measure.sh 24'`. A day later, before any
      reboot (the samples are on tmpfs), copy `samples.tsv` and the relay's `on-pi ms` lines off and run
      `tools/measure/analyze.py` on them. **Stop and report if the on hours' p95 is more than 10 ms over the off
      hours'.** `pi` measured -0.03 ms, 2.4% of a core, 133 MiB at peak.
   4. ✅ Keep the caps (CPUQuota=25%, MemoryMax=300M) unless its numbers need others; then `FEED_CAPTURE_HOST=pi2 sh
      deploy.sh --start` (owner's OK): the capture full-time, and the weekly copy to its spare each Sunday.
   5. Alerts are pi-health's once the capture is enabled; leave alert-agent's `FEED_CAPTURE_STATUS` unset. Pull its
      data with `sh tools/pull.sh pi2`, into its own folder: the review never mixes the two Pis' timings.
7. ✅ `CHANGELOG_WATCH_HOST=pi2 sh deploy.sh`, then alert-agent's setup from its README and
   `ALERT_AGENT_HOST=pi2 sh deploy.sh`, both **without** `--start`, the webhook and env in place. For pi2: the
   `agent` system user (home 700); `/etc/alert-agent/env` and the changelog-watch webhook copied from `pi` (one
   Discord bot, one Claude login, one GitHub token); **its own VPS pull key**, `alert-agent-pi2` in the VPS's
   `authorized_keys` with the same forced command as `pi`'s, so either can be revoked alone; Claude Code at
   `pi`'s version (`bash -s 2.1.318` to the installer); `install-repos.sh`; then `pi/test-wall.sh` and
   `pi/test-repos.sh` as `agent`, both "ALL CHECKS HELD".
8. ✅ The VPN: `PI_VPN_HOST=pi2 sh deploy.sh`, then the pi-vpn README's "A new Pi". pi2: xray, hysteria and the
   geo files copied from `pi` (identical SHA-256), tunnel `pi2-static` at `static2.edwindover.com`, `NAME=Pi2`,
   `vpn-selftest` all PASS, client files at `C:\Users\Byron\pi2-vpn-client\`. DuckDNS waits for SF.
9. ✅ Prove the standby once: move alert-agent to `pi2` and back (below). A standby that has never run fails on the
   day it is needed. pi2: 2026-11-28, about 2 minutes on pi2, connected and clean, then back to `pi`.
10. ✅ Clone its spare drive, then `sudo clone-spare --verify`. **The first clone onto a drive that already holds
    an image needs `sudo clone-spare -f`**: without it, rpi-clone keeps the old partitions (pi2's spare came out
    with a 5.8 GB root, 100% full, and still passed `--verify`; check `df` on it). `-f` writes a new random disk id,
    so then: put the new id (`lsblk -o NAME,PARTUUID /dev/sda`) in `/etc/clone-spare.conf` and
    `/etc/feed-capture/copy.conf`, and run `sudo clone-spare` once more so the spare carries them. Run it from a real
    terminal (`ssh -t <pi> sudo clone-spare`): rpi-clone asks before writing, and the verify takes a few minutes
    after the copy.
11. ✅ Add its normal ranges to the table below once it has run a day (pi2: 2026-11-29). Measure them again once
    its workload changes (pi2: in SF, a day after feed-relay and feed-capture start).

**The $0.05 place-and-cancel** (step 4.3, and from every new site). No script exists; it is three requests to the
relay from the VPS with that relay's token, each answered with `venue_status`:

1. `POST /v1/order` with `{"client_ref": "<name>-test:1", "payload": {...}}`: 1 contract, `ORDER_TYPE_LIMIT`, price
   `0.05`, `TIME_IN_FORCE_GOOD_TILL_CANCEL`, `participateDontInitiate: true`, on a long-dated market whose best bid
   is far above $0.05 (pi2 used `tec-nfl-afcwest-2027-01-10-w-den`), so it can only rest.
2. A signed `GET /v1/orders/open` with the Pi's key shows it resting; then `POST /v1/order/<id>/cancel` with
   `{"payload": {"marketSlug": ...}}`, and the open orders are empty again.
3. Optionally `POST /v1/orders/open/cancel` with `{"payload": {"slugs": [<that market>]}}`: the dead-man's path,
   scoped to the test market.

**Never send that relay a heartbeat by hand:** it arms the dead-man switch, which cancels every open order on the
account (the bot's too) 5 minutes later. And never an unscoped cancel-all while the bot has orders resting.

### While both Pis are here (2026-11-28 to pi2's move, 2026-12-16)

For those weeks both Pis share one home line and one public IP. What that changes:

- **feed-relay and feed-capture stay stopped on pi2.** Two copies from one address only double each site's polls
  from that address (three for feed-capture's feeds while the desktop recorder still runs), and add no cover: one
  home outage takes out both Pis, and feed-relay feeds no trading yet (every league is `shadow` in the bot). `pi`
  keeps running both throughout, so nothing stops on moving day. They start on pi2 once it is in SF.
- **pmus-relay runs on pi2 from the start** (2026-11-28), as the bot's backup. Relays poll nothing: the standby
  only takes the bot's heartbeats. It covers a failure of `pi` itself.
- **The desktop recorder retires after `pi`'s Sunday read, 2026-11-29**, if it is clean (owner 2026-11-24; the
  sports-trader ROADMAP checkpoint), not after 7 days on both Pis.
- **VPN:** today neither Pi maps external 443 or sets `UP_MBIT`; both serve only their Cloudflare entries. If the
  direct ways in are opened on this router, only `pi` gets the 443 mapping and only `pi` sets `UP_MBIT` (it stays
  here): two Pis each shaping one uplink to just under its rate would let the router queue again. pi2 keeps
  `UP_MBIT` empty until it is measured in SF.
- **On the LAN:** `ssh pi2-local` (`pi2.local`) beside `pi-local`. No DHCP reservation is needed: Tailscale and the
  `.local` names find each Pi whatever its LAN address. A Pi needs one only when the router forwards a port to it
  (the VPN's direct ways in), so `pi` gets one if those are ever opened here (Google Home app, Wi-Fi, Network
  settings, Advanced networking, DHCP IP reservations), and pi2 its SF router's equivalent.
- **Both have the DNS fix** in "Set up by hand", or a router blip can cut fenced services off DNS again.

### Moving day for pi2

Before it leaves:

0. ✅ Bring-up steps 5–11 done: everything installed, the alert-agent standby proven, the spare cloned.
1. ✅ Save `sf-wifi` on pi2 ("Set up by hand"), so it has a Wi-Fi backup in SF. Done 2026-11-28, copied from `pi`;
   the password is still unverified. (It joined in SF on 2026-12-17.)
2. Nothing to move: alert-agent, feed-relay and feed-capture all stay on `pi`.
3. `sudo clone-spare` on pi2 after its last deploy (feed-relay `2e64f2e` on 2026-12-15, still stopped), then shut it
   down with `ssh pi2 sudo poweroff`, from the Mac if the desktop is already off (the one
   time it is right: someone is there to unplug it). Unplug it. The bot loses only its backup: it warns that pi2's
   heartbeat is failing, and `pi` carries every order alone until pi2 is back. pi2 keeps its Tailscale address, so
   nothing in the bot changes. Take the USB reader with the spare out for the trip and pack it separately; it holds
   every secret.

In SF:

4. Put the USB reader back in a blue USB 3 port, plug in Ethernet, then power. Everything after this is remote over
   `ssh pi2`. Check the Wi-Fi backup joined: `nmcli -f NAME,DEVICE con show --active` should list `sf-wifi` on
   `wlan0` (if not, the saved password is wrong: fix it in `sudo nmtui`). Note its LAN addresses above. If pi2
   does not show up on Tailscale, its DNS still points at the home router: see "DNS stays Tailscale's" in "Set up
   by hand" for the fix over `ssh pi2-local`. (Done 2026-12-17: this happened; SF router `10.0.0.1`.)
5. Run the $0.05 place-and-cancel through pi2 (above), first thing: California is not verified for this account.
   If it is refused, the bot needs no change: it marks a relay unusable on its first geo-refused write
   (PMUS_RELAY_SPEC §12.4), and `pi` carries alone. But `pi` then has no backup until it is resolved, and if `pi`
   fails before this check, the first order sent through pi2 is the one that finds out. Take it to the owner.
   ✅ 2026-12-17 21:49 UTC (owner OK): from SF, placed through pi2 (200, `ECV90HY016TG`, rested), canceled by id
   (200), 0 open after; scoped cancel-all not used. California works for this account.
6. Bring-up step 3's checks from the SF address. Then feed-relay with `FEED_RELAY_POLL_PHASE=0.5` (`ssh pi2 'sudo
   systemctl enable --now feed-relay'`, after the bot's `relay.pis` entry of Bring-up step 5), and feed-capture's
   measurement and start (Bring-up step 6).
   2026-12-17: the checks all passed from SF (PM US; NBB, LNB and the other feed-relay hosts 200; `reachability.py`
   "all reachable"). feed-relay enabled and running on pi2 with phase 0.5, `/healthz` 200 from the VPS. Measurement
   started (22:00 UTC, 24 h). `FEED_RELAY_PI2_TOKEN` in the VPS `.env` (old one `~/env.bak-2026-12-17`), bot restarted
   22:10 UTC: it reads both Pis, pi2 with 0 failures. 2026-12-18: the measurement passed (relay p95 -0.01 ms with the capture on; numbers in feed-capture's README) and
   feed-capture started on pi2 at 22:06 UTC, `0047f8b`, the same as `pi`.
7. **Which Pi is primary** is the bot's config (`PMUS_RELAY_URL` primary, `PMUS_RELAY_BACKUP_URL` backup), not
   speed. Compare both legs of an order for each Pi: VPS to Pi (`tailscale ping` from the VPS, or `/healthz` timed)
   and Pi to PM US: `sudo /opt/pi-health/pi-health --latency` on each Pi prints both, against its 7-day normal
   (and pi-health posts if either slows down for 30 minutes). If pi2 is clearly faster, swap the two in the VPS
   `.env` (a bot restart), along with the two `_NAME`s.
   2026-12-17, pi2's first half hour in SF: VPS leg pi 168-177 ms, pi2 158-159 ms; PM US leg pi 106 ms, pi2 104 ms.
   Both direct. A 10-18 ms edge on a ~280 ms round trip, from one half hour: no swap yet. Look again once pi2 has a
   few days of SF history (its 7-day normal is still mostly home).
8. The VPN moving-day steps for pi2 (pi-vpn README), `UP_MBIT` measured on the SF line, and each Pi's
   `net-watchdog` given the other as a second peer ("Set up by hand").
   2026-12-17: ✅ watchdog peers on both Pis. SF router: an Xfinity gateway at `10.0.0.1`, UPnP off; a public IPv4
   (`sudo vpn-netcheck`; CGNAT not ruled out until the gateway's WAN IP is read), global IPv6. pi2 has no DuckDNS name
   yet. `vpn-speedtest`: uploads 124-215 Mbit/s over two runs (one low outlier, otherwise 176-215), suggested
   `UP_MBIT` 111 then 158; Cloudflare refused the download test (403). Not yet: the router's port forward, DuckDNS,
   `ufw` 443, `PUBLIC_IP4`, the phone test, the spare. Client files (2026-12-18): both Pis' copied to the Mac,
   `~/pi-vpn-client` and `~/pi2-vpn-client` (700/600), while the desktop is off; pi2's subscription serves `Pi2-CF`
   and `Pi2-CF-IP` only. `UP_MBIT=150` set 2026-12-18 22:10 UTC,
   after the measurement (`/etc/default/vpn-qos`, old copy `.bak-2026-12-18`); CAKE active, relay heartbeats fine.
   **The SF gateway is the landlord's** (their Xfinity account; the label's Wi-Fi password is not the admin login),
   so no port forward or UPnP for now. `vpn-selftest` in SF: the Cloudflare tunnel PASS (exits from the SF line),
   REALITY and Hysteria2 PASS on loopback. pi2 serves its Cloudflare entries only, as before the move, unless the
   landlord adds a forward. The direct ways in stay `pi`'s, at home. Whether the gateway passes inbound IPv6 is
   untested (the VPS has no IPv6; a phone on mobile data could test it, with 443 open in `ufw`).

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

## Tested

Done for real on the hardware, on `pi` from 2026-10-31 to 2026-11-04 and with pi2 from 2026-11-28, so they need
not be re-proven unless the setup behind them changes. Repeat the relevant ones on pi2.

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
| Ethernet pulled for 16 s on pi2 (2026-11-29) | Wi-Fi took over the same second, back on Ethernet 2 s after the cable returned; no heartbeat missed, nothing in the bot's log |
| Relay failover and fail-back between `pi` and `pi2` (2026-11-28, `pi`'s relay stopped 4 minutes) | Failover to pi2 after 3 missed beats (76 s), 31 s hold; pi2 carried 4 real orders; fail-back after 302 s healthy, 30 s hold. No dead-man fire, no cancels |

## Performance checks

Run these after deploying a change to one of the repos, or whenever the Pi or the network seems off. Compare
against the normal ranges below. Measure rates over a known window: the kernel's lifetime counters (`nstat -a`)
pile up over the uptime and mean little on their own.

### Normal ranges

Update them when a Pi's workload changes. `pi` was measured 2026-11-22 with everything running. pi2 was measured
2026-11-29 at home with only pmus-relay (standby) and the VPN running, so its numbers are a floor: expect them
near `pi`'s once feed-relay and feed-capture start in SF, and measure again then.

| Measure | `pi` | pi2 (relay + VPN only) | Investigate |
|---|---|---|---|
| Established TCP connections (whole Pi) | 8–25 | 5 | > 50 |
| TIME-WAIT (whole Pi) | 0–15 | 0–1 | > 100 |
| SYN-SENT (half-open) at any moment | 0–2 | 0 | > 10 in several snapshots in a row |
| New outbound connections per minute | ~13, ~60 with feed-capture running | under 1 (2 in 5 minutes) | > 300 |
| SYN retransmits per minute | 0 on a healthy network | 0 | > 30 while the network is healthy |
| CLOSE-WAIT per service | 0–6 | 1 (pmus-relay) | growing hour after hour |
| Memory: feed-relay / pmus-relay / alert-agent / feed-capture | ~60 MB / ~40 MB / 450–650 MB / ~70 MB (peak 133 MB, 2026-11-23) | — / ~35 MB (peak 39 MB) / — / — | climbing between checks |
| Memory: tailscaled / cloudflared / xray / hysteria | | ~67 / ~21 / ~9 / ~5 MB | climbing between checks |
| Round trip to the VPS / one PM US request (`pi-health --latency`, 7-day normal) | 170 ms / 104 ms | 169 ms / 110 ms (home) | pi-health posts after 30 slow minutes |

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
