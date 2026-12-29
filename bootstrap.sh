#!/usr/bin/env bash
# Run from an interactive Ubuntu SSH session. See README.md for the GitHub command.
set +x
set -Eeuo pipefail

repo=SerjKomarovsky/vps-bootstrap
compose_sha256=54a3f9c0a5f8c3b306edde1d3c71ccf60cab0f6b9b0b8af2bf91c1cced0e1e82
dest=/opt/amnezia-vpn

fail() {
    printf 'Setup stopped: %s\n' "$*" >&2
    exit 1
}

check_host() {
    (( EUID == 0 )) || fail "Run with sudo or as root."
    [[ -r /etc/os-release ]] || fail "Ubuntu is required."
    . /etc/os-release
    [[ $ID == ubuntu ]] || fail "This installer targets Ubuntu."
    case "$VERSION_ID" in
        22.04|24.04|26.04|26.10) ;;
        *) fail "Unsupported Ubuntu release: $VERSION_ID" ;;
    esac
    case "$(dpkg --print-architecture)" in
        amd64|arm64) ;;
        *) fail "Use an amd64 or arm64 VPS." ;;
    esac
    if [[ ! -c /dev/net/tun ]]; then
        modprobe tun 2>/dev/null || true
        [[ -c /dev/net/tun ]] || fail "Enable /dev/net/tun with the VPS provider first."
    fi
    exec 3<>/dev/tty || fail "Use an interactive SSH terminal."
    exec 9>/run/lock/amnezia-vpn.lock
    flock -n 9 || fail "Another installer is already running."
    if [[ -z $ssh_port ]]; then
        read -r -p "SSH listening port on this VPS: " ssh_port <&3
    fi
    [[ $ssh_port =~ ^[1-9][0-9]{0,4}$ ]] && (( ssh_port <= 65535 )) ||
        fail "Invalid SSH port."
    [[ $ssh_port != 54845 ]] || fail "SSH conflicts with the web UI on TCP 54845."
}

fetch_compose() {
    local target="$stage/compose-final.yml"
    if [[ $ref == local ]]; then
        cp -- "$(dirname -- "${BASH_SOURCE[0]}")/compose-final.yml" "$target"
    else
        curl -fsSL --proto '=https' --retry 3 --connect-timeout 15 \
            "https://raw.githubusercontent.com/$repo/$ref/compose-final.yml" -o "$target"
    fi
    printf '%s  %s\n' "$compose_sha256" "$target" | sha256sum --check --status ||
        fail "Compose checksum mismatch. Use bootstrap.sh and compose-final.yml from the same revision."
}

install_packages() {
    export DEBIAN_FRONTEND=noninteractive
    local -a apt_cmd=(apt-get -o DPkg::Lock::Timeout=180)
    "${apt_cmd[@]}" update
    "${apt_cmd[@]}" install -y ca-certificates curl openssl ufw
    if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
        local package
        for package in docker.io docker-compose docker-compose-v2 podman-docker containerd runc; do
            if [[ $(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true) == installed ]]; then
                fail "Found conflicting package $package. Install a compatible Docker Engine and Compose plugin first."
            fi
        done
        install -d -m 0755 /etc/apt/keyrings
        curl -fsSL --proto '=https' --retry 3 https://download.docker.com/linux/ubuntu/gpg -o "$stage/docker.asc"
        install -m 0644 "$stage/docker.asc" /etc/apt/keyrings/docker.asc
        cat > "$stage/docker.sources" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $VERSION_CODENAME
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
        install -m 0644 "$stage/docker.sources" /etc/apt/sources.list.d/docker.sources
        "${apt_cmd[@]}" update
        "${apt_cmd[@]}" install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    fi
    systemctl enable --now docker
    docker compose version
    local engine
    engine=$(docker version --format '{{.Server.Version}}')
    dpkg --compare-versions "$engine" ge 28.0.0 ||
        fail "Upgrade Docker Engine to 28+ for localhost port isolation."
}

prepare_password() (
    local first second digest terminal
    if [[ -f $dest/.env && $rotate == no ]]; then
        printf 'Reusing the saved web UI password.\n'
        install -m 0600 "$dest/.env" "$stage/.env"
        return
    fi
    terminal=$(stty -g <&3)
    trap 'stty "$terminal" <&3' EXIT
    trap 'exit 1' INT TERM HUP
    stty -echo <&3
    while true; do
        IFS= read -rs -p 'Web UI password for admin: ' first <&3 || fail "Password entry cancelled."
        printf '\n' >&3
        [[ -n $first ]] || { printf 'Password cannot be empty.\n' >&3; continue; }
        IFS= read -rs -p 'Confirm web UI password: ' second <&3 || fail "Password entry cancelled."
        printf '\n' >&3
        [[ $first == "$second" ]] && break
        printf 'Passwords differ. Try again.\n' >&3
    done
    digest=$(printf '%s' "$first" | openssl dgst -sha256 -binary | openssl base64 -A)
    unset first second
    (umask 077; printf 'WEB_UI_PASSWORD=%s\n' "$digest" > "$stage/.env")
)

configure_firewall() {
    local state
    state=$(LC_ALL=C ufw status)
    if [[ $state == "Status: inactive"* ]]; then
        printf 'Enabling UFW for SSH on TCP %s and VPN on UDP 54844.\n' "$ssh_port"
        ufw allow "$ssh_port/tcp"
        ufw allow 54844/udp
        ufw default deny incoming
        ufw default allow outgoing
        ufw --force enable
    elif [[ $state == "Status: active"* ]]; then
        printf 'Preserving active UFW policy and existing SSH restrictions.\n'
        ufw allow 54844/udp
    else
        fail "Cannot determine UFW status."
    fi
}

compose() {
    local dir=$1
    shift
    docker compose -p amnezia-vpn --env-file "$dir/.env" -f "$dir/compose-final.yml" "$@"
}

main() {
    local connection=${SSH_CONNECTION:-}
    ssh_port=${1:-${connection##* }}
    ref=${2:-master}
    rotate=no
    if [[ ${3:-} == --reset-password ]]; then rotate=yes; fi
    (( $# <= 3 )) && [[ $# -lt 3 || $rotate == yes ]] ||
        fail "Usage: bootstrap.sh [SSH_PORT] [REF|local] [--reset-password]"
    check_host
    unset WEB_UI_PASSWORD COMPOSE_FILE COMPOSE_PROJECT_NAME
    install -d -m 0700 "$dest"
    stage=$(mktemp -d "$dest/.setup.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    fetch_compose
    install_packages
    prepare_password
    compose "$stage" config --quiet
    compose "$stage" pull
    configure_firewall
    mv -f "$stage/compose-final.yml" "$dest/compose-final.yml"
    mv -f "$stage/.env" "$dest/.env"
    compose "$dest" up -d --wait --wait-timeout 180
    compose "$dest" ps
    compose "$dest" exec -T app nslookup example.org 10.2.0.200 >/dev/null ||
        fail "Containers started, but the DNS lookup from the VPN container failed. Check outbound TCP/UDP 53."
    cat <<EOF

VPN stack started. Unbound answered a lookup from the app container.
From your computer, open an SSH tunnel (use your usual SSH host and port):
  ssh -N -L 54845:127.0.0.1:54845 user@your-vps
Open http://127.0.0.1:54845 and sign in as admin.
In the UI, set the server port to 54844/UDP and DNS to 10.2.0.200.
Allow UDP 54844 in your VPS provider firewall.
EOF
}

# Keep the stream carrying the installer separate from commands and prompts.
main "$@" </dev/null
