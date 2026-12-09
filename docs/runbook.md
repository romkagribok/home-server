# Runbook

How to turn a Mac into the home server described in the [README](../README.md), how to add a
service, how to keep it updated and how to check it. Commands that run on the server say so;
the rest run on your admin Mac. The examples call the server `homeserver` and its admin account
`$USER`.

---

## 1. Before you start

- A Mac on Apple silicon that can stay plugged in. A laptop works with the lid closed.
- An admin Mac you already use, with an SSH key (`ssh-keygen -t ed25519` if you have none).
- A free [Tailscale](https://tailscale.com) account.
- An external USB keyboard, until SSH works.

Your home network does not matter. Many providers put homes behind carrier-grade NAT (the
router's WAN address is in `100.64.0.0/10`), which makes port forwarding impossible. This setup
never needs it, because everything inbound arrives through Tailscale, which only connects
outwards. Leave the router with no port forwards and turn UPnP off.

## 2. Build the machine

At the machine, with the external keyboard, until step 5. After that, over SSH.

1. **Start clean.** System Settings, General, Transfer or Reset, Erase All Content and Settings.
   In the setup assistant: one admin account, skip the Apple ID, Location Services off,
   FileVault off (see [Why FileVault is off](#why-filevault-is-off)). Set the time zone by hand.
2. **Sharing.** System Settings, General, Sharing: set the local hostname to `homeserver`. Turn on
   Remote Login and Screen Sharing, both for the admin user only.
3. **Keyboard at the lock screen.** System Settings, Privacy & Security: set "Allow accessories to
   connect" to Always, so a USB keyboard works at the lock screen.
4. **Update macOS**, and in System Settings, General, Software Update turn on automatic checking,
   downloading and installing.
5. **Your key on the server**, from the admin Mac: `ssh-copy-id homeserver.local`.
6. **Never sleep**, including with the lid closed (on the server):

   ```bash
   sudo pmset -a disablesleep 1 sleep 0 disksleep 0
   ```

7. **SSH with keys only.** Copy [`ssh/000-keys-only.conf`](../ssh/000-keys-only.conf) to
   `/etc/ssh/sshd_config.d/` on the server. The `000-` prefix sorts it before macOS's own
   `100-macos.conf`, and sshd keeps the first value it reads.

   ```bash
   scp ssh/000-keys-only.conf homeserver.local:/tmp/
   ssh homeserver.local 'sudo install -m 644 -o root -g wheel /tmp/000-keys-only.conf /etc/ssh/sshd_config.d/ && sudo sshd -t'
   ```

   No restart is needed; macOS starts sshd per connection.
8. **Log in by itself after a restart, and lock at once** (on the server). `sysadminctl -autologin`
   fails with `SACSetAutoLoginPassword error:22` when run as plain root over SSH, so it runs
   inside the logged-in user's session:

   ```bash
   sudo launchctl asuser "$(id -u)" sysadminctl -autologin set -userName "$USER" -password '<password>'
   sysadminctl -screenLock immediate -password '<password>'
   ```

9. **Silence** (on the server): `sudo nvram StartupMute=%01` and
   `osascript -e "set volume output muted true"`.
10. **Homebrew** (on the server): install it from [brew.sh](https://brew.sh), then put its path
    in `~/.zshenv`, not only `~/.zprofile`, or one-command SSH (`ssh homeserver 'docker ps'`)
    cannot find `docker`, `colima` or `tailscale`:

    ```bash
    echo 'eval "$(/opt/homebrew/bin/brew shellenv zsh)"' >> ~/.zshenv
    ```

### Why FileVault is off

The container runtime starts at login, so the machine has to log in by itself after a restart
or a power cut, and macOS does not allow automatic login with FileVault on. The disk is still
hardware-encrypted, but someone who steals the machine and boots it is stopped only by the
screen lock. Revisit this if the runtime ever moves to a boot-time service.

## 3. Tailscale

Use the open-source daemon from Homebrew, not the Mac App Store app: only the daemon runs before
anyone logs in, and only it supports Funnel on macOS. On the server:

```bash
brew install --formula tailscale
sudo brew services start tailscale     # /Library/LaunchDaemons/sh.brew.tailscale.plist
sudo tailscale up --operator=$USER --hostname=homeserver
```

Then in the Tailscale admin console, Machines, `homeserver`: **Disable key expiry.** Without it
the server drops off the tailnet after 180 days and nobody is at the machine to log it in again.

This daemon does not change the Mac's DNS settings and does not update itself (section 6).

### Ways in

| Way in | From | Notes |
|---|---|---|
| `ssh homeserver` | Any device on your tailnet, anywhere | Keys only |
| `ssh homeserver.local` | Home network | Keys only |
| Screen Sharing to `homeserver` | Tailnet or home network | Account password; needed for anything with a dialog |
| External keyboard and the lid | At the machine | Last resort |

**Locked out?** If the admin Mac's key is lost: Screen Sharing over the tailnet, open Terminal,
add the new public key to `~/.ssh/authorized_keys`. If Tailscale is also down: the same from the
home network with `homeserver.local`. If both fail: lid and keyboard.

Every device on your tailnet can reach the server's SSH and Screen Sharing ports. Remove devices
you no longer use from the admin console.

## 4. Containers

[Colima](https://github.com/abiosoft/colima) runs the Linux VM; `docker` and `docker compose`
are the clients. On the server:

```bash
brew install colima docker docker-compose
mkdir -p ~/.docker
printf '{\n  "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"]\n}\n' > ~/.docker/config.json

sudo mkdir -p /opt/srv && sudo chown $USER /opt/srv
colima start --cpu 4 --memory 4 --disk 60 --vm-type vz --mount-type virtiofs --mount /opt/srv
colima stop
brew services start colima             # ~/Library/LaunchAgents/sh.brew.colima.plist, starts at login
```

- The flags are saved in `~/.colima/default/colima.yaml` and reused by the service. Size CPU and
  memory to your machine; the values above suit an 8 GB Mac.
- `--mount /opt/srv` replaces Colima's default, which shares your whole home folder with the VM,
  writable. The VM sees only `/opt/srv`, read-only. Containers keep their data in named volumes,
  which live inside the VM.
- The VM type and disk size cannot be changed later without `colima delete`, which keeps volumes
  only if run without `--data`.
- Published ports leave the VM through an SSH forwarder, so `lsof` on the server shows `ssh` as
  the listener.
- Colima's FAQ warns that a macOS restart can leave it broken. If `colima status` says so:
  `colima stop --force`, then `brew services restart colima`.

## 5. One layout for every service

```text
/opt/srv/
  caddy/        compose.yml, Caddyfile        (from this repo's caddy/)
                sites/<service>.caddy         private door
                public/<service>.caddy        public door
                cloudflare/<service>.caddy    Cloudflare door (custom domains, optional)
  <service>/    compose.yml, .env (mode 600)
```

Rules:

1. One directory and one Compose project per service, with its own named volumes and `.env`.
2. A service publishes no ports. It joins the external Docker network `edge`, and Caddy reaches
   it by container name.
3. Caddy is the only container with published ports, and all of them are bound to loopback. Never
   publish a port without the `127.0.0.1:` prefix.
4. A service is private unless a file for it is deliberately placed in `public/` or
   `cloudflare/`.

The private and public doors are separate because Tailscale Funnel publishes a whole port: pointing it at a single
Caddy site would make every service public.

| Door | Caddy site | Host port | Tailscale | Address | Who |
|---|---|---|---|---|---|
| Private | `:80`, imports `sites/*.caddy` | `127.0.0.1:8080` | `tailscale serve --bg --https=8443 8080` | `https://homeserver.<tailnet>.ts.net:8443` | Your tailnet |
| Public | `:81`, imports `public/*.caddy` | `127.0.0.1:8081` | `tailscale funnel --bg --https=443 8081` | `https://homeserver.<tailnet>.ts.net` | The internet |
| Cloudflare | `:82`, imports `cloudflare/*.caddy`, else 404 | `127.0.0.1:8082` | none: `cloudflared` (section 5, Cloudflare door) | Your own domains | The internet |

TLS ends in `tailscaled` on the host, and the hop to Caddy is loopback. Funnel is a beta
feature: it listens only on ports 443, 8443 and 10000, gives you this one hostname and has
unpublished bandwidth limits. Each public service therefore gets a path on that hostname, not a
name of its own.

### Install Caddy

```bash
scp -r caddy homeserver:/opt/srv/
ssh homeserver 'docker compose -f /opt/srv/caddy/compose.yml up -d'
ssh homeserver 'tailscale serve --bg --https=8443 8080'
ssh homeserver 'tailscale funnel --bg --https=443 8081'    # only once you have a public service
```

`tailscale serve status` shows both doors. No access log is configured; add one per service
only if you know nothing secret travels in its URLs.

### Add a service

```bash
ssh homeserver 'mkdir /opt/srv/<service>'
scp compose.yml homeserver:/opt/srv/<service>/
# private: sites/   public: public/
ssh homeserver 'printf "handle_path /<service>/* {\n\treverse_proxy <service>:<port>\n}\n" > /opt/srv/caddy/sites/<service>.caddy'
ssh homeserver 'docker compose -f /opt/srv/<service>/compose.yml up -d && docker compose -f /opt/srv/caddy/compose.yml restart'
```

The service's `compose.yml` joins `edge` and publishes nothing:

```yaml
services:
  <service>:
    image: <image>
    restart: unless-stopped
    networks: [edge]
networks:
  edge:
    external: true
```

### Cloudflare door (custom domains)

Optional. Funnel gives you one `ts.net` name; for your own domain, a Cloudflare Tunnel sends
visitors to Caddy's `:82`. It needs a domain whose DNS is on Cloudflare (free plan).

How it fits the rules: `cloudflared` runs on the Mac, not on `edge`, so it can reach only
`127.0.0.1:8082`, never a service directly. Its config sends every hostname to Caddy, and only
the files in `cloudflare/` decide which service answers; any other hostname gets 404. Cloudflare
ends TLS for your domain and so sees the traffic in clear.

Set it up once, on the server. `tunnel login` prints a URL: open it in any browser, sign in and
pick the domain.

```bash
brew install cloudflared
cloudflared tunnel login                    # writes ~/.cloudflared/cert.pem
cloudflared tunnel create homeserver        # prints the tunnel UUID, writes ~/.cloudflared/<UUID>.json

sudo mkdir -p /etc/cloudflared
sudo install -m 600 -o root -g wheel ~/.cloudflared/<UUID>.json /etc/cloudflared/
sed "s/<TUNNEL-UUID>/<UUID>/g" cloudflared/config.yml | sudo tee /etc/cloudflared/config.yml >/dev/null
sudo cloudflared --config /etc/cloudflared/config.yml tunnel ingress validate
sudo cloudflared service install            # LaunchDaemon com.cloudflare.cloudflared, starts at boot
# The installed daemon runs bare `cloudflared` (prints usage, exits). Give it the tunnel:
P=/Library/LaunchDaemons/com.cloudflare.cloudflared.plist
sudo plutil -replace ProgramArguments -json '["/opt/homebrew/bin/cloudflared","--config","/etc/cloudflared/config.yml","--no-autoupdate","tunnel","run"]' $P
sudo launchctl bootout system $P; sudo launchctl bootstrap system $P
curl -s http://127.0.0.1:20241/ready        # {"status":200,"readyConnections":4,...}
rm ~/.cloudflared/<UUID>.json               # the root-owned copy is the one in use
```

Running `cloudflared service install` again rewrites the plist; repeat the `plutil` line after it.
`--no-autoupdate` because Homebrew owns updates (section 6).

(`cloudflared/config.yml` comes from this repo; copy it to the server first.) Logs:
`/Library/Logs/com.cloudflare.cloudflared.err.log`. Keep `~/.cloudflared/cert.pem`: it is what
lets you create DNS routes; anyone holding it can manage tunnels on your account.

Add a hostname for a service:

```bash
ssh homeserver 'cloudflared tunnel route dns homeserver example.com'     # CNAME to the tunnel
ssh homeserver 'printf "@example host example.com\nhandle @example {\n\treverse_proxy <service>:<port>\n}\n" > /opt/srv/caddy/cloudflare/<service>.caddy'
ssh homeserver 'docker compose -f /opt/srv/caddy/compose.yml restart'
```

Give each file's matcher a unique name (`@example`): all files share one Caddy site.

Monitoring and backups belong to each service, because only the service knows what healthy
means and which data matters.

## 6. Updates

| What | How (on the server) | Restart |
|---|---|---|
| macOS | Automatic (section 2, step 4) | By itself; services come back through automatic login |
| Tailscale | `brew upgrade tailscale && sudo brew services restart tailscale` | No. Do it from the home network or with Screen Sharing ready: it drops the tailnet briefly |
| Colima, Docker clients | `brew upgrade colima docker docker-compose && brew services restart colima` | Containers restart |
| cloudflared | `brew upgrade cloudflared && sudo launchctl kickstart -k system/com.cloudflare.cloudflared` | Tunnel reconnects in seconds |
| Caddy | Change the image tag in `caddy/compose.yml`, then `docker compose up -d` | Caddy only |
| Service images | Per service | Per service |

Nothing but macOS updates itself. Run `brew outdated` monthly.

## 7. Check it

```bash
scripts/check.sh homeserver
```

It reads back every setting above over SSH, changes nothing, prints `ok` or `FAIL` per line,
and exits non-zero if anything failed. It also lists the TCP listeners that are not on loopback.
Expect only sshd, Screen Sharing, `tailscaled`, and `limactl` on `*:53` (Colima's DNS, which is
reachable from your home network only). With the Cloudflare door installed it also checks that
`cloudflared` runs and its tunnel is connected.

After the first build, also test what the script cannot:

- **Restart and power cut.** Restart the server, and later cut its power and plug it back in.
  Within a couple of minutes `scripts/check.sh` should pass and your containers should be up,
  with nobody at the machine.
- **From outside.** With a phone off Wi-Fi and off the tailnet, the public door should answer
  and port 8443 should not.
