# mike-agents

[Paseo](https://paseo.sh) + Claude Code, Codex and OpenCode on a DigitalOcean
droplet, behind HTTPS. Run agents from a browser on any device instead of your
laptop.

## Setup

**1. Droplet** — DigitalOcean → Create → Droplet:

- Image: **Marketplace → Docker**
- Size: **2 GB / 1 vCPU** (~$12/mo). The $6 tier OOMs during the build.
- Auth: SSH key

**2. DNS** — point an A record at the droplet IP. Wait for `dig +short paseo.yourdomain.com`.

**3. Deploy** — SSH in as root:

```bash
git clone https://github.com/mikenicklas/mike-agents.git /opt/mike-agents
cd /opt/mike-agents
./bootstrap.sh                  # swap, firewall, dirs, .env
openssl rand -base64 24         # password for the next step
nano .env                       # set PASEO_HOSTNAME, ACME_EMAIL, PASEO_PASSWORD
docker compose up -d --build    # ~5-10 min on 1 vCPU
```

Open `https://paseo.yourdomain.com` and enter your `PASEO_PASSWORD`.
(The page loads without a password by design; the API behind it doesn't.)

## Sign the agents in

Subscription OAuth, no API keys. Each prints a URL + one-time code — open it on
your phone, type the code. Run once; credentials persist in `paseo-home/`.

Shell in **as `paseo`** (as root the credentials land outside the volume and
vanish on restart):

```bash
docker compose exec -u paseo paseo bash
```

```bash
git config --global user.name "Michael Scott"
git config --global user.email "michael.scott@dundermifflin.com"

gh auth login && gh auth setup-git

claude                     # press `c` to copy URL; paste the code it shows back
codex login --device-auth  # code expires in 15 min
opencode                   # then /connect → pick Claude Pro/Max or ChatGPT Plus/Pro
```

> **Codex needs device codes enabled first**, or login fails: ChatGPT → Settings
> → Security → device code authorization. Workspace accounts need an admin.

Verify: `gh auth status`, `codex login status`, and `/status` inside `claude`
(there should be **no `API key` row** — a key would outrank your subscription).

## Add a project

Clone into `/workspace` — the only directory agents can touch:

```bash
docker compose exec -u paseo paseo bash -c 'cd /workspace && gh repo clone YOU/some-project'
```

In the UI, add a project at `/workspace/some-project`. Pick **worktree
isolation** when creating a workspace so each task gets its own branch.

## Operating it

```bash
docker compose logs -f paseo              # logs
docker compose exec -u paseo paseo bash   # shell
docker compose build --pull --no-cache && docker compose up -d   # update Paseo + agents
rsync -az root@DROPLET_IP:/opt/mike-agents/paseo-home/ ./backup/ # back up logins + state
```

Turn on DigitalOcean backups ($2.40/mo). `paseo-home/` is the only irreplaceable
directory.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `403 Invalid Host header` | `PASEO_HOSTNAME` doesn't match the URL |
| Loads but never connects | Wrong `PASEO_PASSWORD` — check `docker compose logs paseo` |
| Output freezes mid-run | Caddy buffering; needs `flush_interval -1` |
| No certificate | DNS not resolving, or port 80 blocked |
| Codex stuck on `localhost:1455` | You ran plain `codex login`; use `--device-auth` |
| Logins gone after rebuild | You logged in as root, not `-u paseo` |
| `EACCES` in agents | `chown -R 1000:1000 paseo-home workspace` |
| Build killed | Out of memory — check `swapon --show` |

## Notes

- Only 80/443 are exposed; the daemon has no published port.
- `PASEO_PASSWORD` is the only thing between the internet and an agent that can
  push to your repos.
- Agents aren't sandboxed — they reach anything mounted in. Keep `/workspace` as
  the only code mount.
- No Paseo Hub here. Hub adds GitHub/Slack triggers and needs Postgres + a public
  URL; it dispatches to this daemon, so it can be added later without changing
  anything. See [the Hub docs](https://paseo.sh/docs/hub).
