# mike-agents

A [Paseo](https://paseo.sh) daemon + web UI on a single DigitalOcean droplet, so
Claude Code, Codex and OpenCode run on a server instead of a laptop. Open a
browser on an iPad or phone, log in, pick a repo, start a session.

```
  iPad / phone / laptop
          |  https
          v
  [ Caddy ]  :80 :443      <- only thing exposed to the internet, auto TLS
          |  internal docker network
          v
  [ paseo ]  :6767         <- daemon + bundled web UI, password protected
          |
    /workspace             <- your git clones
    /home/paseo            <- daemon state + agent logins  (BACK THIS UP)
```

**No Paseo Hub here, on purpose.** Hub is a separate service (needs Postgres, a
GitHub App, webhooks) whose job is triggering agents from GitHub/Slack/Discord
events. It is not required to use the web UI. Adding it later is two commands and
does not change anything in this repo — see [Later: adding Hub](#later-adding-hub).

---

## What you need first

- A DigitalOcean account
- A domain you can add a DNS record to
- An SSH key on your laptop (`~/.ssh/id_ed25519.pub`)

---

## 1. Create the droplet

In DigitalOcean: **Create → Droplets**.

| Setting | Value |
| --- | --- |
| Image | **Marketplace → Docker** (Docker + compose preinstalled) |
| Size | Basic → Regular → **2 GB / 1 vCPU / 50 GB** (~$12/mo) |
| Region | Whichever is closest to you |
| Authentication | **SSH key** — not password |
| Hostname | `paseo` |

> The $6/mo 1 GB size will boot but dies during the npm install. 2 GB is the
> floor. Resizing up later is a reboot, so start here and grow if it feels good.

Then SSH in:

```bash
ssh root@YOUR_DROPLET_IP
```

## 2. Point DNS at it

Add an **A record** at your DNS provider:

```
paseo.yourdomain.com   ->   YOUR_DROPLET_IP
```

Check it has propagated before continuing — Caddy cannot get a certificate until
it resolves:

```bash
dig +short paseo.yourdomain.com
```

## 3. Clone this repo onto the droplet

```bash
git clone https://github.com/YOU/mike-agents.git /opt/mike-agents
cd /opt/mike-agents
```

## 4. Bootstrap

```bash
./bootstrap.sh
```

This adds a 2 GB swapfile, opens only 22/80/443 in the firewall, turns on
automatic security updates, creates `paseo-home/` and `workspace/` owned by
uid 1000 (the container's user), and copies `.env.example` to `.env`.

## 5. Fill in `.env`

```bash
openssl rand -base64 24     # copy the output
nano .env
```

```ini
PASEO_HOSTNAME=paseo.yourdomain.com
ACME_EMAIL=michael.scott@dundermifflin.com
PASEO_PASSWORD=<the generated password>
```

## 6. Start it

```bash
docker compose up -d --build
```

First build takes 5–10 minutes on 1 vCPU (it compiles nothing, but npm is slow).
Watch the certificate get issued:

```bash
docker compose logs -f caddy
```

Then open **`https://paseo.yourdomain.com`** and enter your `PASEO_PASSWORD`.

> The UI page itself loads without a password by design — that is not a bug. The
> API and WebSocket behind it are what require auth.

---

## 7. Signing the agents in

The web UI is up but the agents have no credentials yet. Do this once; everything
lands in `/home/paseo` and survives restarts and rebuilds.

Get a root shell in the container **as the `paseo` user** (this matters — as root
the credentials land in the wrong home directory):

```bash
docker compose exec -u paseo paseo bash
```

### Git identity

Agents can't commit without this.

```bash
git config --global user.name  "Michael Scott"
git config --global user.email "michael.scott@dundermifflin.com"
```

### GitHub

```bash
gh auth login          # choose HTTPS, then "Login with a web browser"
gh auth setup-git      # makes plain `git clone/push` use the same credential
```

`gh auth login` prints a one-time code and a URL. Open the URL on your laptop,
paste the code. No callback port needed.

### Claude Code

```bash
claude
```

It prints a URL and waits for a code. Open the URL on your laptop, approve, paste
the code back. Type `/exit` when you land in the prompt.

### Codex

Codex's OAuth flow redirects to `http://localhost:1455`, which does not exist on
a headless droplet. Two options:

**Option A — API key (simplest).** Put `OPENAI_API_KEY=sk-...` in `.env`, then
`docker compose up -d`. Nothing else to do.

**Option B — ChatGPT subscription login.** Tunnel port 1455 through SSH:

1. On the droplet, uncomment the `ports:` block under the `paseo` service in
   `compose.yml`, then `docker compose up -d`.
2. On your **laptop**: `ssh -L 1455:127.0.0.1:1455 root@YOUR_DROPLET_IP`
3. In that SSH session: `docker compose -f /opt/mike-agents/compose.yml exec -u paseo paseo codex login`
4. Open the printed URL in your laptop browser. The callback now reaches the
   container through the tunnel.
5. Re-comment the `ports:` block and `docker compose up -d`.

### OpenCode

```bash
opencode auth login
```

Pick a provider and paste its API key.

### Verify

```bash
claude --version && codex --version && opencode --version
exit
```

---

## 8. Add your first project

Clone repos into `/workspace` — that is the only directory the agents can touch:

```bash
docker compose exec -u paseo paseo bash -c 'cd /workspace && gh repo clone YOU/some-project'
```

Then in the web UI, add a project pointing at `/workspace/some-project`. Paseo's
model is **project → workspace → session**: a workspace is one task with its own
directory, and it can hold several sessions at once (an agent, a terminal, a diff
view). Choose **worktree isolation** when creating a workspace and each task gets
its own git branch and directory automatically, which is what you want for
parallel one-off tasks against the same repo.

---

## Day-to-day

```bash
cd /opt/mike-agents

docker compose logs -f paseo        # daemon logs
docker compose ps                   # is it healthy?
docker compose restart paseo        # bounce it
docker compose exec -u paseo paseo bash   # shell inside
```

### Updating

Paseo and the agent CLIs are pinned into the image, so upgrading is a rebuild:

```bash
cd /opt/mike-agents
git pull                                # if you changed the Dockerfile
docker compose build --pull --no-cache  # pulls newest paseo + newest agent CLIs
docker compose up -d
docker image prune -f                   # reclaim disk
```

Your logins and repos are in volumes and are unaffected.

### Backups

Everything irreplaceable is in `paseo-home/` — agent OAuth tokens, gh
credentials, daemon state, session history. `workspace/` is just git clones.

```bash
# From your laptop
rsync -az --delete root@YOUR_DROPLET_IP:/opt/mike-agents/paseo-home/ ./paseo-home-backup/
```

Also turn on **DigitalOcean weekly backups** ($2.40/mo on a $12 droplet) — for a
non-devops setup that is the highest value-per-effort thing you can buy.

---

## Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `403 Invalid Host header` | `PASEO_HOSTNAME` in `.env` doesn't match the domain in the URL. Fix and `docker compose up -d`. |
| Page loads, spinner never connects | Check `docker compose logs paseo`. Usually a wrong `PASEO_PASSWORD`. |
| Output freezes mid-run | `flush_interval -1` missing from the Caddyfile — Caddy is buffering the stream. |
| Mixed-content / `ws://` error | `PASEO_TRUSTED_PROXIES` not covering the compose network, so the daemon ignores `X-Forwarded-Proto` and tells the browser `ws://` on an `https://` page. |
| Caddy can't get a certificate | DNS not resolving yet, or port 80 blocked. `dig +short paseo.yourdomain.com` and `ufw status`. |
| `EACCES` / permission denied in agents | `chown -R 1000:1000 paseo-home workspace` on the host. |
| Build killed around npm install | Out of memory. Confirm swap is on: `swapon --show`. |
| Everything slow, agents get killed | 2 GB is tight with several concurrent sessions. Resize the droplet. |

---

## Later: adding Hub

When you want to `@paseo` a GitHub issue and have work kick off automatically,
you add Hub. It does **not** replace any of this — Hub dispatches to the daemon
you already have running (it doesn't even clone repos; it uses the daemon's
`cwd`). You would:

1. Stand up Hub — either the hosted one, or self-host it (a second service plus
   Postgres, per <https://paseo.sh/docs/hub/self-hosting>).
2. Enroll this daemon:
   ```bash
   docker compose exec -u paseo paseo paseo hub login https://hub.example.com
   docker compose exec -u paseo paseo paseo hub connect
   ```
3. Commit workflow YAML under `.paseo/` in the repos you want triggers for.

One thing to know before relying on it: events that arrive while a daemon is
offline **fail immediately and are not queued or retried**. So if you go this
route, the droplet needs to actually stay up.

## Security notes

- The only ports open to the internet are 80 and 443, both Caddy. The daemon has
  no published port.
- `PASEO_PASSWORD` is the only thing between the internet and an agent that can
  push to your repos. Use a long generated one, and don't reuse it.
- Agents run as the unprivileged `paseo` user, but that is not a sandbox — they
  can reach anything mounted into the container. Keep `/workspace` as the only
  code mount, and don't mount the Docker socket.
- Paseo never sees your provider API keys; each agent CLI holds its own.
