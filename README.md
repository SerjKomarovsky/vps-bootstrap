# Ubuntu VPS bootstrap

Install AmneziaWG UI and a private Unbound resolver on a fresh Ubuntu VPS. The installer starts the Docker Compose stack in the background. You create the VPN server and client profiles in the web UI.

## Install

Use an interactive SSH session with Bash, curl, sudo access, and a working TUN device. The installer accepts Ubuntu 22.04, 24.04, 26.04, and 26.10 on amd64 and arm64. Check that the VPS and client networks leave `10.2.0.0/24` available for Docker.

```bash
curl -fsSL https://raw.githubusercontent.com/SerjKomarovsky/vps-bootstrap/master/bootstrap.sh | sudo bash -s -- "${SSH_CONNECTION##* }"
```

If logged in as root without sudo, omit `sudo`. The final argument passes the current server-side SSH port to the installer. If it is unavailable, the installer asks for the port. Enter your **web UI password** twice when prompted. The prompts hide your input. Only the base64-encoded SHA-256 digest required by AmneziaWG is written to `/opt/amnezia-vpn/.env` with permissions `0600`. Keep that file private.

The command runs code from the current default branch as root. To use a reviewed revision, replace `COMMIT_SHA` below with its full commit ID. Both downloads will use that revision. The container images still follow their `latest` tags.

```bash
(ref=COMMIT_SHA; curl -fsSL "https://raw.githubusercontent.com/SerjKomarovsky/vps-bootstrap/$ref/bootstrap.sh" | sudo bash -s -- "${SSH_CONNECTION##* }" "$ref")
```

## Connect

1. Allow your SSH port and inbound UDP 54844 in the VPS provider firewall. Unbound needs outbound UDP and TCP 53.
2. On your computer, use your normal SSH login and port to start a tunnel. Keep it open while using the UI.

   ```bash
   ssh -N -L 54845:127.0.0.1:54845 user@your-vps
   ```

3. Open [the admin UI](http://127.0.0.1:54845) and sign in as `admin` with the password you entered.
4. Create a server with port `54844` and DNS `10.2.0.200`. The [AmneziaWG UI](https://github.com/mycelium-mesh/amneziawg-ui/blob/master/DOCS.md) sets DNS separately from the API default. Check that the endpoint is your public VPS address or hostname.
5. Export the client profile and connect. For split tunneling, include `10.2.0.200/32` in the client's AllowedIPs. On a connected client with nslookup, run `nslookup example.org 10.2.0.200` to check DNS through the tunnel.

## What changes on the VPS

- Refreshes the APT package index and installs prerequisites, UFW, and Docker Engine with Compose from [Docker's APT repository](https://docs.docker.com/engine/install/ubuntu/). Reuses a compatible existing installation. Requires Engine 28 or newer for [localhost isolation](https://docs.docker.com/engine/network/port-publishing/).
- If UFW is inactive, allows the SSH port and UDP 54844 before enabling default-deny inbound and default-allow outbound. Existing rules remain. If active, adds only the VPN rule. [Docker can bypass UFW](https://docs.docker.com/engine/network/packet-filtering-firewalls/), so Compose binds the HTTP UI to loopback and leaves DNS unpublished.
- Checks the Compose checksum, validates the configuration, pulls the images, starts the services, and checks DNS from the app container. VPN data lives in the Docker volume `amnezia-vpn_data`. Back it up privately before moving servers if you want to keep your keys and peers.

## Maintenance

Rerun the install command to pull current images and reuse the saved password. To replace the password, append `master --reset-password` to the first install command. A restart can briefly interrupt the VPN.

From a local copy of this repository on the VPS, use the following command to install with the adjacent Compose file.

```bash
sudo bash bootstrap.sh "${SSH_CONNECTION##* }" local
```

To check status or troubleshoot a failed startup, run these commands on the VPS.

```bash
sudo docker compose -f /opt/amnezia-vpn/compose-final.yml ps
sudo docker compose -f /opt/amnezia-vpn/compose-final.yml logs --tail 50
sudo ufw status verbose
```

When editing `compose-final.yml`, update `compose_sha256` in `bootstrap.sh` with the output hash from `sha256sum compose-final.yml`. Commit both files together.
