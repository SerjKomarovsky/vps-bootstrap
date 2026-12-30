# These functions are sourced by scripts/bootstrap.sh.
# Collect or reuse the settings for the VPN deployment.

validate_install_settings() {
    [[ $web_ui_user =~ ^[A-Za-z0-9_.-]+$ ]] ||
        fail "The web UI username may contain letters, numbers, dots, underscores, and hyphens."
    [[ $vpn_port =~ ^[1-9][0-9]{0,4}$ ]] && (( vpn_port <= 65535 )) ||
        fail "The VPN UDP port must be between 1 and 65535."
}

prepare_environment() {
    if [[ -f $dest/.env ]]; then
        print_message info "Reusing the saved setup values."
        install -m 0600 "$dest/.env" "$stage/.env"
        web_ui_user=$(sed -n 's/^WEB_UI_USER=//p' "$stage/.env")
        vpn_port=$(sed -n 's/^DEFAULT_PORT=//p' "$stage/.env")
        web_ui_user=${web_ui_user:-admin}
        vpn_port=${vpn_port:-54844}
        validate_install_settings
    else
        print_message prompt "Web UI username [admin]: " "" >&3
        read -r web_ui_user <&3 || fail "Setup cancelled."
        print_message prompt "VPN UDP port [54844]: " "" >&3
        read -r vpn_port <&3 || fail "Setup cancelled."
        web_ui_user=${web_ui_user:-admin}
        vpn_port=${vpn_port:-54844}
        validate_install_settings
        bash "$stage/scripts/change-web-ui-password.sh" --initialize "$stage/.env"
        printf 'WEB_UI_USER=%s\nDEFAULT_PORT=%s\n' "$web_ui_user" "$vpn_port" >> "$stage/.env"
    fi
}
