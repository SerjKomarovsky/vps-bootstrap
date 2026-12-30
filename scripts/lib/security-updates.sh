# Configure Ubuntu's daily APT security updates.

configure_security_updates() {
    print_message info "Enabling daily Ubuntu security updates."
    cat > "$stage/security-updates.conf" <<'EOF'
APT::Periodic::Enable "1";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
EOF
    install -m 0644 "$stage/security-updates.conf" /etc/apt/apt.conf.d/99-vps-bootstrap-security-updates
    local settings
    settings=$(apt-config shell enabled APT::Periodic::Enable lists APT::Periodic::Update-Package-Lists upgrades APT::Periodic::Unattended-Upgrade reboot Unattended-Upgrade::Automatic-Reboot)
    grep -qx "enabled='1'" <<< "$settings" &&
        grep -qx "lists='1'" <<< "$settings" &&
        grep -qx "upgrades='1'" <<< "$settings" &&
        grep -qx "reboot='false'" <<< "$settings" ||
        fail "Another APT configuration file overrides the update schedule."
    systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
    systemctl is-active --quiet apt-daily.timer && systemctl is-active --quiet apt-daily-upgrade.timer ||
        fail "The APT update timers are not active."
}
