# These functions are sourced by scripts/bootstrap.sh.
# Apply the SSH and VPN firewall rules.

configure_host_firewall() {
    local state
    state=$(LC_ALL=C ufw status)
    if [[ $state == "Status: inactive"* ]]; then
        print_message info "Enabling UFW for SSH on TCP $ssh_port."
        ufw allow "$ssh_port/tcp"
        ufw default deny incoming
        ufw default allow outgoing
        ufw --force enable
    elif [[ $state == "Status: active"* ]]; then
        print_message info "Preserving active UFW policy and existing SSH restrictions."
    else
        fail "Cannot determine UFW status."
    fi
}

allow_vpn_firewall() {
    print_message info "Allowing VPN traffic on UDP $vpn_port in UFW."
    ufw allow "$vpn_port/udp"
}
