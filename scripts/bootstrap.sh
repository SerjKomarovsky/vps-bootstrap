#!/usr/bin/env bash
# Run from an interactive Ubuntu SSH session. See README.md for the GitHub command.
set +x
set -Eeuo pipefail

repo=SerjKomarovsky/vps-bootstrap
dest=/opt/amnezia-vpn

print_message() {
    local level=$1 message=$2 ending=${3-$'\n'} color
    case "$level" in
        info|prompt) color=36 ;;
        warning) color=33; message="Warning: $message" ;;
        error) color=31; message="Error: $message" ;;
    esac
    if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        printf '\033[%sm%s\033[0m%s' "$color" "$message" "$ending"
    else
        printf '%s%s' "$message" "$ending"
    fi
}

fail() {
    print_message error "Setup stopped: $*" >&2
    exit 1
}

fetch_file() {
    local file=$1 digest=$2 target="$stage/$1"
    mkdir -p -- "$(dirname -- "$target")"
    if [[ $ref == local ]]; then
        cp -- "$(dirname -- "${BASH_SOURCE[0]}")/../$file" "$target"
    else
        curl -fsSL --proto '=https' --retry 3 --connect-timeout 15 \
            "https://raw.githubusercontent.com/$repo/$ref/$file" -o "$target"
    fi
    printf '%s  %s\n' "$digest" "$target" | sha256sum --check --status ||
        fail "$file checksum mismatch. Use all installer files from the same revision."
}

# Verify each file before loading any setup functions.
stage_installer_files() {
    fetch_file docker-compose.yml cfd41d09d9daf4110499741f6a69b1eb7a18831314564266d7464bace2c72974
    fetch_file scripts/change-web-ui-password.sh 702ff8ba290fa7be41ec8f032ec9dfdc118e839ca8b52506f0f9619054140dba
    fetch_file scripts/harden-ssh.sh 77a6096e8c0362cfd7e7c211bbd5b2dc9557ad8eca2ca4d69b5a37fd9950c67f
    fetch_file scripts/lib/check-host.sh 96c980d4bbd831a7dec00806d2880c049ec0ac373552ebfc94c683368b8b4e66
    fetch_file scripts/lib/install-packages.sh f97b7578925264bf59c771c133e35ac147f25488b5d406ec8fad57349cfba5f2
    fetch_file scripts/lib/security-updates.sh 94f800211384d27fce1b496382980381bbf89cf5977771fb3e815622ea1a4014
    fetch_file scripts/lib/prepare-environment.sh 8189708d199b027b61be2fa7989d98ccc6aa359c9f046b061bfd71715f503712
    fetch_file scripts/lib/configure-firewall.sh d15e0e8d5f5bfd276cc4de6d0c356aea49bb3dc041cddf13c1c355fe05d1385b
    fetch_file scripts/lib/vpn-stack.sh 93e0e065eb5c493a78acd55564cbb4462953e50f16c91e467fd51f2153d5605f
    fetch_file unbound/unbound.conf 50fdc6cacc56b8b81d45af1245b64387a84686805405ee0a2b887edf364841f6
    fetch_file unbound/a-records.conf 79f3e839b96f149a406a4cadb61f761b71f00365d10a3e342ad411d75488d0fd
    fetch_file unbound/srv-records.conf 32d0090f662407fbf47467a4b7adcff55aa2eb08011ed7789e6c30521397d605
}

print_connection_details() {
    print_message info "
VPN stack started. Unbound answered a lookup from the app container.
From your computer, open an SSH tunnel (use your usual SSH host and port):
  ssh -N -L 54845:127.0.0.1:54845 user@your-vps
Open http://127.0.0.1:54845 and sign in as $web_ui_user.
In the UI, set the server port to $vpn_port/UDP and DNS to 10.2.0.200.
Allow UDP $vpn_port in your VPS provider firewall."
}

main() {
    local connection=${SSH_CONNECTION:-}
    ssh_port=${1:-${connection##* }}
    ref=${2:-master}
    (( $# <= 2 )) || fail "Usage: scripts/bootstrap.sh [SSH_PORT] [REF|local]"
    (( EUID == 0 )) || fail "Run with sudo or as root."

    # Keep concurrent installs and password changes from editing the same files.
    exec 9>/run/lock/amnezia-vpn.lock
    flock -n 9 || fail "An installer or password change is already running."
    unset WEB_UI_PASSWORD WEB_UI_USER DEFAULT_PORT COMPOSE_FILE COMPOSE_PROJECT_NAME
    install -d -m 0700 "$dest"
    stage=$(mktemp -d "$dest/.setup.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT

    stage_installer_files
    source "$stage/scripts/lib/check-host.sh"
    source "$stage/scripts/lib/install-packages.sh"
    source "$stage/scripts/lib/security-updates.sh"
    source "$stage/scripts/lib/prepare-environment.sh"
    source "$stage/scripts/lib/configure-firewall.sh"
    source "$stage/scripts/lib/vpn-stack.sh"

    check_host
    install_packages
    configure_security_updates
    prepare_environment
    prepare_stack
    configure_firewall
    install_stack_files
    start_stack
    install -m 0755 "$stage/scripts/change-web-ui-password.sh" "$dest/change-web-ui-password.sh"
    install -m 0755 "$stage/scripts/harden-ssh.sh" "$dest/harden-ssh.sh"
    verify_stack
    print_connection_details
}

# Keep the stream carrying the installer separate from commands and prompts.
main "$@" </dev/null
