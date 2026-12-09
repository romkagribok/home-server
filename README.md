# home-server

Turn a spare Mac into a secure, always-on home server for your own projects: no open ports, no
static IP, no cloud VM. It works behind carrier-grade NAT and keeps running with the lid closed.

```text
     internet              internet (your domain)           your devices (tailnet)
        │                          │                                 │
 tailscale funnel :443      Cloudflare ─► cloudflared        tailscale serve :8443
        │                          │                                 │
        ▼                          ▼                                 ▼
  127.0.0.1:8081            127.0.0.1:8082                    127.0.0.1:8080
        └───────────────────────► caddy ◄────────────────────────────┘
               :81 public/*.caddy   :82 cloudflare/*.caddy   :80 sites/*.caddy
                                      │
                             docker network "edge"
                            ┌─────────┼─────────┐
                         service   service   service      (no published ports)
```

## How it holds up

- **Nothing listens on the internet.** Tailscale connects outwards, so the router needs no port
  forwards. Admin access (SSH with keys only, Screen Sharing) is reachable from your tailnet only.
- **One front door.** Caddy is the only container with published ports, and all of them are
  bound to loopback. Services join the `edge` network and publish nothing.
- **Private by default.** A service is reachable from your tailnet only, unless you deliberately
  put its Caddy file in `public/` (Funnel's `ts.net` name) or `cloudflare/` (your own domain).
- **Comes back by itself.** The Mac never sleeps and logs in automatically after a restart or a
  power cut. Colima and the containers start at login, and macOS updates install themselves.
- **Minimal VM sharing.** The Linux VM sees only `/opt/srv`, read-only, not your home folder.

The trade-off: FileVault is off so the machine can log in by itself. The
[runbook](docs/runbook.md#why-filevault-is-off) explains it.

## What's here

| Path | What |
|---|---|
| [`docs/runbook.md`](docs/runbook.md) | Build the machine, Tailscale, Colima, the service layout, updates |
| [`caddy/`](caddy) | The shared Caddy: `compose.yml`, `Caddyfile`, empty `sites/`, `public/` and `cloudflare/` |
| [`cloudflared/config.yml`](cloudflared/config.yml) | Optional Cloudflare Tunnel for your own domains: sends everything to Caddy |
| [`ssh/000-keys-only.conf`](ssh/000-keys-only.conf) | sshd drop-in that turns off password logins |
| [`scripts/check.sh`](scripts/check.sh) | Read-back over SSH: every setting, `ok`/`FAIL`, non-zero exit on failure |

## Quick start

1. Follow [`docs/runbook.md`](docs/runbook.md) sections 1 to 5.
2. Run `scripts/check.sh homeserver` until every line says `ok`.
3. Add your first service with the recipe in section 5.

Your projects then assume this server exists. Each one ships its own `compose.yml` and Caddy
file, plus its own monitoring and backups.

## Tested on

An M2 MacBook (8 GB RAM) running macOS 27.2 with the lid closed, behind carrier-grade NAT, since
November 2026. Restarts and hard power-offs bring every container back within 90 seconds with
nobody at the machine.

macOS on Apple silicon only. Other machines would need a different runbook.

## License

[MIT](LICENSE)
