# Ubuntu VPS bootstrap

Set up a fresh Ubuntu VPS, then optionally deploy AmneziaWG UI and a private Unbound resolver. You can run the security setup first and add Docker or the VPN later.

## Install

Use an SSH session with Bash, curl, and sudo access. The installer accepts Ubuntu 22.04, 24.04, 26.04, and 26.10 on amd64 and arm64.

Run the bootstrap without setup options to open the interactive menu:

```bash
curl -fsSL https://raw.githubusercontent.com/SerjKomarovsky/vps-bootstrap/master/scripts/bootstrap.sh | sudo bash -s -- "${SSH_CONNECTION##* }"
```

In the menu, press Enter for security setup or enter one or more names, such as `security docker`. You can also pass `--menu` explicitly or select steps directly with the following options before the SSH port argument.

| Option | What it runs |
| --- | --- |
| `--security` | UFW for SSH, Ubuntu security updates, and installation of the SSH hardening helper |
| `--firewall` | UFW for SSH |
| `--updates` | Ubuntu security updates |
| `--docker` | Docker Engine and Compose |
| `--vpn` | Docker if needed, AmneziaWG, and Unbound |
| `--all` | Security and VPN setup |

Combine options, for example `--security --docker`. When UFW setup and VPN setup are both selected, the installer also adds the VPN UDP rule. With `--vpn` alone, configure any inbound rules you need separately, including at the VPS provider.

Pass `--all` to skip the menu and run the full setup. For VPN setup, use an interactive terminal and a working TUN device. Check that the VPS and client networks leave `10.2.0.0/24` available for Docker.

```bash
curl -fsSL https://raw.githubusercontent.com/SerjKomarovsky/vps-bootstrap/master/scripts/bootstrap.sh | sudo bash -s -- --all "${SSH_CONNECTION##* }"
```

If logged in as root without sudo, omit `sudo`. The final argument passes the current server-side SSH port to the installer. If it is unavailable, the installer asks for the port. Press Enter to use the standard SSH port, `22`, or enter your custom port.

On the first install, enter your web UI username and VPN UDP port, or press Enter to use `admin` and `54844`. Then enter your **web UI password** twice. The installer hides your password and saves the username, port, and password hash in `/opt/amnezia-vpn/.env` with permissions `0600`. Reruns reuse these settings.

The command runs code from the current default branch as root. To use a reviewed revision, replace `COMMIT_SHA` below with its full commit ID. All installer files will come from that revision. The container images still follow their `latest` tags.

```bash
(ref=COMMIT_SHA; curl -fsSL "https://raw.githubusercontent.com/SerjKomarovsky/vps-bootstrap/$ref/scripts/bootstrap.sh" | sudo bash -s -- --all "${SSH_CONNECTION##* }" "$ref")
```

## Connect

1. Allow your SSH port and the VPN UDP port you chose in the VPS provider firewall. Unbound needs outbound UDP and TCP 53.
2. On your computer, use your normal SSH login and port to start a tunnel. Keep it open while using the UI.

   ```bash
   ssh -N -L 54845:127.0.0.1:54845 user@your-vps
   ```

3. Open [the admin UI](http://127.0.0.1:54845) and sign in with the username and password you entered.
4. Create a server with the VPN port you chose and DNS `10.2.0.200`. The [AmneziaWG UI](https://github.com/mycelium-mesh/amneziawg-ui/blob/master/DOCS.md) sets DNS separately from the API default. Check that the endpoint is your public VPS address or hostname.
5. Export the client profile and connect. For split tunneling, include `10.2.0.200/32` in the client's AllowedIPs. On a connected client with nslookup, run `nslookup example.org 10.2.0.200` to check DNS through the tunnel.

## What changes on the VPS

- Refreshes the APT package index and installs prerequisites, UFW, and Docker Engine with Compose from [Docker's APT repository](https://docs.docker.com/engine/install/ubuntu/). Reuses a compatible existing installation. Requires Engine 28 or newer for [localhost isolation](https://docs.docker.com/engine/network/port-publishing/).
- Enables and verifies daily [Ubuntu unattended updates](https://ubuntu.com/server/docs/how-to/software/automatic-updates/) using the VPS's configured APT sources and unattended-upgrade origins. The bootstrap turns off automatic reboots. Maintain Docker Engine and container image updates separately.
- If UFW is inactive, allows the SSH port and the selected VPN UDP port before enabling default-deny inbound and default-allow outbound. Existing rules remain. If active, adds only the VPN rule. [Docker can bypass UFW](https://docs.docker.com/engine/network/packet-filtering-firewalls/), so Compose binds the HTTP UI to loopback and leaves DNS unpublished.
- Checks the Compose checksum, validates the configuration, pulls the images, starts the services, and checks DNS from the app container. VPN data lives in the Docker volume `amnezia-vpn_data`. Back it up privately before moving servers if you want to keep your keys and peers.

## SSH hardening

After running the security setup, open a second SSH session as a non-root user and verify that
key authentication and `sudo` both work. For a key-only login test, connect
with `ssh -o PreferredAuthentications=publickey user@your-vps` from your
computer, adding `-p YOUR_SSH_PORT` if needed. Keep both sessions open and
run this on the VPS:

```bash
sudo /opt/vps-bootstrap/harden-ssh.sh "$SSH_CONNECTION"
```

Confirm the prompt. The script disables password, keyboard-interactive, and
direct root SSH logins. It checks the resulting authentication and web UI
tunnel settings for the current connection before reloading SSH, and
restores the previous drop-in if validation or reload fails. Open a new
key-based session after the change before closing the original one.

To also install Fail2Ban and enable its SSH jail on your current SSH port,
append `--with-fail2ban`. To inspect the jail, run
`sudo fail2ban-client status sshd`.

## Maintenance

Unbound loads the `.conf` files in `unbound/` through a read-only mount. Edit
`unbound/unbound.conf` for resolver settings, `unbound/a-records.conf` for A
and PTR records, and `unbound/srv-records.conf` for SRV records. The
[Unbound image](https://github.com/klutchell/unbound-docker/blob/main/README.md#usageexamples)
manages its own DNSSEC trust anchor and runtime files.

After editing the repository copies, update their checksums in
`scripts/bootstrap.sh` before rerunning the installer. It copies the
configuration to `/opt/amnezia-vpn/unbound/` and recreates Unbound so it
loads the new settings.

Rerun the install command to pull current images and reuse the saved password.

To change the web UI password, run this on the VPS and enter the new password twice.

```bash
sudo /opt/amnezia-vpn/change-web-ui-password.sh
```

The script recreates only the AmneziaWG container, which can briefly interrupt the VPN. On an older installation without the script, copy `scripts/change-web-ui-password.sh` from this repository to the VPS and run it with `sudo bash change-web-ui-password.sh`.

From the root of a local copy of this repository on the VPS, run:

```bash
sudo bash scripts/bootstrap.sh "${SSH_CONNECTION##* }" local
```

To check status or troubleshoot a failed startup, run these commands on the VPS.

```bash
sudo docker compose -f /opt/amnezia-vpn/docker-compose.yml ps
sudo docker compose -f /opt/amnezia-vpn/docker-compose.yml logs --tail 50
sudo ufw status verbose
```

## Installer layout

The scripts use cyan for information and prompts, yellow for warnings, and red for errors in interactive terminals. Set `NO_COLOR=1` in the script's environment to turn colors off.

`scripts/bootstrap.sh` runs the full setup in order. The files it loads from `scripts/lib/` each handle one part of the setup.

| File | Job |
| --- | --- |
| `check-host.sh` | Check Ubuntu, TUN, and SSH prerequisites |
| `install-packages.sh` | Install UFW, Docker, and other system packages |
| `security-updates.sh` | Enable and verify the daily APT update timers |
| `prepare-environment.sh` | Prompt for or reuse the saved setup values |
| `configure-firewall.sh` | Apply the SSH and VPN rules in UFW |
| `vpn-stack.sh` | Prepare, start, and verify the Compose deployment |

When editing a file listed in `stage_installer_files`, update its SHA-256 checksum in `scripts/bootstrap.sh` and commit the files together. The installer downloads and verifies only the files needed for the selected parts.
