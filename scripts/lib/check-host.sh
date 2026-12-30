# These functions are sourced by scripts/bootstrap.sh.
# Check Ubuntu, TUN, and SSH prerequisites.

check_host() {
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
    if [[ -z $ssh_port ]]; then
        print_message prompt "SSH listening port on this VPS [22]: " "" >&3
        read -r ssh_port <&3 || fail "Setup cancelled."
        ssh_port=${ssh_port:-22}
    fi
    [[ $ssh_port =~ ^[1-9][0-9]{0,4}$ ]] && (( ssh_port <= 65535 )) ||
        fail "Invalid SSH port."
    [[ $ssh_port != 54845 ]] || fail "SSH conflicts with the web UI on TCP 54845."
}
