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
    fetch_file scripts/lib/check-host.sh b9cd254b296f9c4d26597503292674b2031e61c4b712110d3f57992b72ae38af
    fetch_file scripts/lib/install-packages.sh 5a67bf15259a797035e9fb36615c04da398e88fda460e7b4655a9585bea6ba13
    if [[ $run_security == yes ]]; then
        fetch_file scripts/harden-ssh.sh 77a6096e8c0362cfd7e7c211bbd5b2dc9557ad8eca2ca4d69b5a37fd9950c67f
    fi
    if [[ $run_firewall == yes ]]; then
        fetch_file scripts/lib/configure-firewall.sh 5ebbd1874cd9061d1827aec4af62a30c52af762e1029c0628a5522abd6ed3b6f
    fi
    if [[ $run_updates == yes ]]; then
        fetch_file scripts/lib/security-updates.sh 94f800211384d27fce1b496382980381bbf89cf5977771fb3e815622ea1a4014
    fi
    if [[ $run_vpn == yes ]]; then
        fetch_file docker-compose.yml cfd41d09d9daf4110499741f6a69b1eb7a18831314564266d7464bace2c72974
        fetch_file scripts/change-web-ui-password.sh 702ff8ba290fa7be41ec8f032ec9dfdc118e839ca8b52506f0f9619054140dba
        fetch_file scripts/lib/prepare-environment.sh 8189708d199b027b61be2fa7989d98ccc6aa359c9f046b061bfd71715f503712
        fetch_file scripts/lib/vpn-stack.sh 93e0e065eb5c493a78acd55564cbb4462953e50f16c91e467fd51f2153d5605f
        fetch_file unbound/unbound.conf 50fdc6cacc56b8b81d45af1245b64387a84686805405ee0a2b887edf364841f6
        fetch_file unbound/a-records.conf 79f3e839b96f149a406a4cadb61f761b71f00365d10a3e342ad411d75488d0fd
        fetch_file unbound/srv-records.conf 32d0090f662407fbf47467a4b7adcff55aa2eb08011ed7789e6c30521397d605
    fi
}

show_usage() {
    cat <<'EOF'
Usage: scripts/bootstrap.sh [OPTIONS] [SSH_PORT] [REF|local]

  --security  Set up UFW and Ubuntu security updates, and install the SSH hardening helper.
  --firewall  Set up UFW for SSH. Also add the VPN UDP rule when combined with --vpn.
  --updates   Set up daily Ubuntu security updates.
  --docker    Install Docker Engine and Compose.
  --vpn       Install Docker if needed and deploy AmneziaWG and Unbound.
  --all       Run security and VPN setup.
  --menu      Choose parts interactively (default when no options are given).
  --help      Show this help.

Combine options such as --security --docker. Use an empty argument for SSH_PORT
to detect it from your session. REF defaults to master.
EOF
}

select_part() {
    case "$1" in
        security) run_security=yes; run_firewall=yes; run_updates=yes ;;
        firewall) run_firewall=yes ;;
        updates) run_updates=yes ;;
        docker) run_docker=yes ;;
        vpn) run_vpn=yes; run_docker=yes ;;
        all) select_part security; select_part vpn ;;
        *) fail "Unknown setup part: $1. See --help." ;;
    esac
}

choose_parts() {
    local -a choices
    local part
    print_message prompt "Choose setup parts (security, firewall, updates, docker, vpn, all) [security]: " "" >&3
    read -r -a choices <&3 || fail "Setup cancelled."
    if (( ${#choices[@]} == 0 )); then
        choices=(security)
    fi
    for part in "${choices[@]}"; do
        select_part "$part"
    done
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

setup_vpn() {
    source "$stage/scripts/lib/prepare-environment.sh"
    source "$stage/scripts/lib/vpn-stack.sh"

    unset WEB_UI_PASSWORD WEB_UI_USER DEFAULT_PORT COMPOSE_FILE COMPOSE_PROJECT_NAME
    prepare_environment
    prepare_stack
    if [[ $run_firewall == yes ]]; then
        allow_vpn_firewall
    fi
    install -d -m 0700 "$dest"
    install_stack_files
    start_stack
    install -m 0755 "$stage/scripts/change-web-ui-password.sh" "$dest/change-web-ui-password.sh"
    if [[ $run_security == yes ]]; then
        install -m 0755 "$stage/scripts/harden-ssh.sh" "$dest/harden-ssh.sh"
    fi
    verify_stack
    print_connection_details
}

main() {
    local connection=${SSH_CONNECTION:-} menu=no selected=no
    local run_security=no run_firewall=no run_updates=no run_docker=no run_vpn=no
    local -a packages=(ca-certificates curl)

    while [[ ${1:-} == --* ]]; do
        case "$1" in
            --help) show_usage; return ;;
            --menu) menu=yes ;;
            *) select_part "${1#--}"; selected=yes ;;
        esac
        shift
    done
    (( $# <= 2 )) || fail "Too many arguments. See --help."
    (( EUID == 0 )) || fail "Run with sudo or as root."
    ssh_port=${1:-${connection##* }}
    ref=${2:-master}

    if [[ $menu == yes && $selected == yes ]]; then
        fail "Use --menu on its own or select parts with options."
    fi
    if [[ $selected == no ]]; then
        menu=yes
        exec 3<>/dev/tty || fail "Use an interactive terminal for the setup menu or select parts with options."
        choose_parts
    fi
    if [[ $menu == no ]] && { [[ $run_vpn == yes ]] || [[ $run_firewall == yes && -z $ssh_port ]]; }; then
        exec 3<>/dev/tty || fail "Use an interactive terminal for setup prompts."
    fi

    # Share the lock with SSH hardening and password changes.
    exec 9>/run/lock/amnezia-vpn.lock
    flock -n 9 || fail "Another VPS setup or maintenance command is running."
    stage=$(mktemp -d)
    trap 'rm -rf -- "$stage"' EXIT
    stage_installer_files
    source "$stage/scripts/lib/check-host.sh"
    source "$stage/scripts/lib/install-packages.sh"

    check_host
    if [[ $run_firewall == yes ]]; then
        resolve_ssh_port
        packages+=(ufw)
    fi
    if [[ $run_updates == yes ]]; then
        packages+=(unattended-upgrades)
    fi
    if [[ $run_vpn == yes ]]; then
        check_vpn_host
        packages+=(openssl)
    fi

    run_apt update
    run_apt install -y "${packages[@]}"
    if [[ $run_firewall == yes ]]; then
        source "$stage/scripts/lib/configure-firewall.sh"
        configure_host_firewall
    fi
    if [[ $run_updates == yes ]]; then
        source "$stage/scripts/lib/security-updates.sh"
        configure_security_updates
    fi
    if [[ $run_security == yes ]]; then
        install -d -m 0755 /opt/vps-bootstrap
        install -m 0755 "$stage/scripts/harden-ssh.sh" /opt/vps-bootstrap/harden-ssh.sh
    fi
    if [[ $run_docker == yes ]]; then
        install_docker
    fi
    if [[ $run_vpn == yes ]]; then
        setup_vpn
    fi
    print_message info "Selected setup steps are complete."
}

# Keep the stream carrying the installer separate from commands and prompts.
main "$@" </dev/null
