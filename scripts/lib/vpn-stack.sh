# These functions are sourced by scripts/bootstrap.sh.
# Validate, install, start, and verify the Compose deployment.

compose() {
    local dir=$1
    shift
    docker compose -p amnezia-vpn --env-file "$dir/.env" -f "$dir/docker-compose.yml" "$@"
}

prepare_stack() {
    compose "$stage" config --quiet
    compose "$stage" pull
}

install_stack_files() {
    install -d -m 0755 "$dest/unbound"
    install -m 0644 "$stage"/unbound/*.conf "$dest/unbound/"
    mv -f "$stage/docker-compose.yml" "$dest/docker-compose.yml"
    mv -f "$stage/.env" "$dest/.env"
}

start_stack() {
    # Recreate Unbound so it reads the installed configuration on reruns.
    compose "$dest" up -d --force-recreate --wait --wait-timeout 180 unbound
    compose "$dest" up -d --wait --wait-timeout 180
}

verify_stack() {
    compose "$dest" ps
    compose "$dest" exec -T app nslookup example.org 10.2.0.200 >/dev/null ||
        fail "Containers started, but the DNS lookup from the VPN container failed. Check outbound TCP/UDP 53."
}
