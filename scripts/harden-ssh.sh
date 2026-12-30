#!/usr/bin/env bash
set +x
set -Eeuo pipefail

fail() {
    local prefix='Error:'
    if [[ -t 2 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        prefix=$'\033[31mError:\033[0m'
    fi
    printf '%s %s\n' "$prefix" "$*" >&2
    exit 1
}

verify_ssh_policy() {
    local effective root_policy policy forwarding permitted
    /usr/sbin/sshd -t || fail "OpenSSH rejected the configuration."
    effective=$(/usr/sbin/sshd -T -C "user=$SUDO_USER,$connection_context")
    root_policy=$(/usr/sbin/sshd -T -C "user=root,$connection_context")
    for policy in "$effective" "$root_policy"; do
        grep -qx 'permitrootlogin no' <<< "$policy" &&
            grep -qx 'passwordauthentication no' <<< "$policy" &&
            grep -qx 'kbdinteractiveauthentication no' <<< "$policy" ||
            fail "An existing OpenSSH setting overrides the hardening policy."
    done
    grep -qx 'pubkeyauthentication yes' <<< "$effective" &&
        grep -Eqx 'authenticationmethods (any|publickey)' <<< "$effective" ||
        fail "Existing authentication settings require manual review to preserve key access."

    forwarding=$(awk '$1 == "allowtcpforwarding" {print $2}' <<< "$effective")
    permitted=$(awk '$1 == "permitopen" {for (i=2; i<=NF; i++) print $i}' <<< "$effective")
    grep -qx 'disableforwarding no' <<< "$effective" &&
        [[ $forwarding == yes || $forwarding == all || $forwarding == local ]] &&
        grep -Eqx 'any|127\.0\.0\.1:(54845|\*)|\*:(54845|\*)' <<< "$permitted" ||
        fail "The effective SSH settings would block the web UI tunnel."
}

restore_ssh_policy() {
    if [[ -f $stage/previous.conf ]]; then
        mv -f -- "$stage/previous.conf" "$ssh_dropin" || return 1
    else
        rm -f -- "$ssh_dropin" || return 1
    fi
    if [[ $reload_attempted == yes ]]; then
        systemctl reload ssh.service || return 1
    fi
    printf 'Restored the previous SSH configuration.\n' >&2
}

finish_ssh_change() {
    local status=$?
    if [[ $changed == yes ]] && ! restore_ssh_policy; then
        printf 'Error: Could not restore or reload the previous SSH configuration. Keep this session open. Backup directory: %s\n' "$stage" >&2
        exit 1
    fi
    rm -rf -- "$stage"
    exit "$status"
}

harden_ssh() (
    ssh_dropin=/etc/ssh/sshd_config.d/00-vps-bootstrap-hardening.conf
    [[ -d /etc/ssh/sshd_config.d && ! -L $ssh_dropin ]] ||
        fail "Expected an Ubuntu OpenSSH drop-in directory and a regular drop-in file."
    systemctl is-active --quiet ssh.service || fail "The Ubuntu ssh.service is not active."
    stage=$(mktemp -d /etc/ssh/.vps-bootstrap.XXXXXXXX)
    changed=no
    reload_attempted=no
    trap finish_ssh_change EXIT
    trap 'exit 1' HUP INT TERM

    if [[ -e $ssh_dropin ]]; then
        [[ -f $ssh_dropin ]] || fail "The SSH drop-in path is not a regular file."
        cp -p -- "$ssh_dropin" "$stage/previous.conf"
    fi
    cat > "$stage/hardening.conf" <<'EOF'
# Managed by vps-bootstrap.
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
    chmod 0644 "$stage/hardening.conf"
    changed=yes
    mv -f -- "$stage/hardening.conf" "$ssh_dropin"
    verify_ssh_policy
    reload_attempted=yes
    systemctl reload ssh.service || fail "Could not reload ssh.service."
    changed=no
)

enable_fail2ban() {
    local jail=/etc/fail2ban/jail.d/99-vps-bootstrap-sshd.local
    apt-get -o DPkg::Lock::Timeout=180 update
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y fail2ban python3-systemd
    cat > "$jail" <<EOF
[sshd]
enabled = true
backend = systemd
port = $ssh_port
EOF
    if ! fail2ban-client -t; then
        fail "Fail2Ban configuration validation failed. Review $jail."
    fi
    systemctl enable --now fail2ban.service
    systemctl reload-or-restart fail2ban.service
    fail2ban-client status sshd
}

main() {
    (( EUID == 0 )) && [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] ||
        fail "Run with sudo from a non-root SSH account."
    (( $# >= 1 && $# <= 2 )) && [[ $# == 1 || $2 == --with-fail2ban ]] ||
        fail 'Usage: sudo bash harden-ssh.sh "$SSH_CONNECTION" [--with-fail2ban]'
    local client_ip client_port server_ip ssh_port extra connection_context confirmation
    read -r client_ip client_port server_ip ssh_port extra <<< "$1"
    [[ $client_ip =~ ^[0-9A-Fa-f:.]+$ && $server_ip =~ ^[0-9A-Fa-f:.]+$ &&
       $ssh_port =~ ^[1-9][0-9]{0,4}$ && -z $extra ]] && (( ssh_port <= 65535 )) ||
        fail "Pass the SSH_CONNECTION value from your current SSH session."
    connection_context="host=$client_ip,addr=$client_ip,laddr=$server_ip,lport=$ssh_port"
    exec 3<>/dev/tty || fail "Run from an interactive SSH terminal."
    printf 'Confirm that a second SSH session works with your key and sudo. Keep both sessions open. Type yes to harden SSH: ' >&3
    read -r confirmation <&3 && [[ $confirmation == yes ]] || fail "SSH hardening cancelled."

    exec 9>/run/lock/amnezia-vpn.lock
    flock -n 9 || fail "Another VPS setup or maintenance command is running."
    harden_ssh
    printf 'SSH hardened. Check a new key-based login before closing this session.\n'
    if [[ ${2:-} == --with-fail2ban ]]; then
        enable_fail2ban
    fi
}

main "$@" </dev/null
