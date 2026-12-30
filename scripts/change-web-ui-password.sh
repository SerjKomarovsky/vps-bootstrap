#!/usr/bin/env bash
set +x
set -Eeuo pipefail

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
    print_message error "Password change stopped: $*" >&2
    exit 1
}

prompt_password_hash() (
    local first second terminal
    exec 3<>/dev/tty || fail "Use an interactive SSH terminal."
    terminal=$(stty -g <&3)
    trap 'stty "$terminal" <&3' EXIT
    trap 'exit 1' INT TERM HUP
    stty -echo <&3
    while true; do
        print_message prompt "Web UI password: " "" >&3
        IFS= read -r first <&3 || fail "Password entry cancelled."
        printf '\n' >&3
        [[ -n $first ]] || { print_message warning "Password cannot be empty." >&3; continue; }
        print_message prompt "Confirm web UI password: " "" >&3
        IFS= read -r second <&3 || fail "Password entry cancelled."
        printf '\n' >&3
        [[ $first == "$second" ]] && break
        print_message warning "Passwords differ. Try again." >&3
    done
    printf '%s' "$first" | openssl dgst -sha256 -binary | openssl base64 -A
)

apply_password() {
    local env_file=$1
    shift
    docker compose -p amnezia-vpn --env-file "$env_file" -f "$compose_file" "$@"
}

main() {
    local digest
    (( EUID == 0 )) || fail "Run with sudo or as root."
    if [[ $# == 2 && $1 == --initialize ]]; then
        digest=$(prompt_password_hash)
        (umask 077; set -o noclobber; printf 'WEB_UI_PASSWORD=%s\n' "$digest" > "$2")
        return
    fi
    (( $# == 0 )) || fail "Usage: change-web-ui-password.sh"

    local dest=/opt/amnezia-vpn compose_file
    compose_file="$dest/docker-compose.yml"
    if [[ ! -f $compose_file ]]; then
        compose_file="$dest/compose-final.yml"
    fi
    [[ -f $compose_file && -f $dest/.env ]] || fail "Install the VPN stack first."
    exec 9>/run/lock/amnezia-vpn.lock
    flock -n 9 || fail "An installer or password change is already running."
    unset WEB_UI_PASSWORD WEB_UI_USER DEFAULT_PORT COMPOSE_FILE COMPOSE_PROJECT_NAME

    digest=$(prompt_password_hash)
    stage=$(mktemp -d "$dest/.password.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    install -m 0600 "$dest/.env" "$stage/previous.env"
    (
        umask 077
        {
            sed -E '/^[[:space:]]*(export[[:space:]]+)?WEB_UI_PASSWORD[[:space:]]*[=:]/d' "$dest/.env"
            printf '\nWEB_UI_PASSWORD=%s\n' "$digest"
        } > "$stage/new.env"
    )

    apply_password "$stage/new.env" config --quiet
    print_message warning "Recreating the AmneziaWG container can briefly interrupt the VPN." >&2
    mv -f "$stage/new.env" "$dest/.env"
    if ! apply_password "$dest/.env" up -d --no-deps --pull never --wait --wait-timeout 60 app; then
        mv -f "$stage/previous.env" "$dest/.env"
        if apply_password "$dest/.env" up -d --no-deps --pull never --wait --wait-timeout 60 app; then
            fail "The app did not accept the update. The previous configuration was restored."
        fi
        fail "The previous password file was restored, but the app could not be restarted. Check the Compose logs."
    fi
    print_message info "Web UI password updated. Sign in again with your new password."
}

main "$@" </dev/null
