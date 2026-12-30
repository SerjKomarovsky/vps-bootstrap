# These functions are sourced by scripts/bootstrap.sh.
# Install the system packages and enable Docker.

install_packages() {
    export DEBIAN_FRONTEND=noninteractive
    local -a apt_cmd=(apt-get -o DPkg::Lock::Timeout=180)
    "${apt_cmd[@]}" update
    "${apt_cmd[@]}" install -y ca-certificates curl openssl ufw unattended-upgrades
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
