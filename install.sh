#!/usr/bin/env bash
set +x
set -euo pipefail
export LC_ALL=C

INSTALL_DIR=/opt/rpi-pihole

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

prompt() {
    local label=$1 default=${2:-} answer
    if [[ -n "$default" ]]; then
        printf '%s [%s]: ' "$label" "$default" >&2
    else
        printf '%s: ' "$label" >&2
    fi
    IFS= read -r answer || die "Input ended before setup was complete."
    printf '%s' "${answer:-$default}"
}

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    printf '%s\n' 'Usage: sudo ./install.sh' \
        'Run on a 64-bit Raspberry Pi with NetworkManager and an active LAN connection.' \
        'The script prompts for a static IPv4 address and a Pi-hole admin password.'
    exit 0
fi

[[ $# -eq 0 ]] || die "Run ./install.sh --help for usage."
[[ $EUID -eq 0 ]] || die "Run this script with sudo on the Raspberry Pi."
[[ $(uname -m) == aarch64 && $(getconf LONG_BIT) == 64 ]] || die "Use 64-bit Raspberry Pi OS."
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
[[ -r "$SCRIPT_DIR/compose.yml" ]] || die "Keep compose.yml next to install.sh."
[[ -t 0 ]] || die "Run from a console or an SSH session with a terminal."
for program in nmcli ip python3; do
    command -v "$program" >/dev/null || die "Required command is missing: $program"
done
systemctl is-active --quiet NetworkManager || die "NetworkManager must be active."
exec 9>/run/lock/rpi-pihole.lock
flock -n 9 || die "Another Pi-hole bootstrap is already running."

default_interface=$(ip -4 route show default | awk '
    /^default / {
        for (i = 1; i < NF; i++) {
            if ($i == "dev") {
                print $(i + 1)
                exit
            }
        }
    }
')
interface=$(prompt "LAN interface" "$default_interface")
[[ -n "$interface" ]] || die "Enter an interface such as eth0 or wlan0."
case "$(nmcli -g GENERAL.TYPE device show "$interface")" in
    ethernet|wifi) ;;
    *) die "Choose a connected Ethernet or Wi-Fi interface." ;;
esac
profile=$(nmcli -g GENERAL.CON-UUID device show "$interface")
[[ "$profile" =~ ^[[:xdigit:]-]{36}$ ]] || die "No active NetworkManager profile for $interface."
current_cidr=$(nmcli -g IP4.ADDRESS device show "$interface" | sed -n '1p')
profile_method=$(nmcli -g ipv4.method connection show uuid "$profile")
saved_cidr=
if [[ "$profile_method" == manual ]]; then
    saved_cidr=$(nmcli -g ipv4.addresses connection show uuid "$profile" | cut -d, -f1)
fi
current_gateway=$(nmcli -g IP4.GATEWAY device show "$interface")
if [[ -n "$current_cidr" ]]; then
    printf 'Current IPv4 address on %s is %s. Choose an unused LAN address outside the DHCP pool.\n' "$interface" "$current_cidr"
fi
static_cidr=$(prompt "Static IPv4 address with prefix (e.g. 192.168.10.8/24)" "$saved_cidr")
gateway=$(prompt "Router IPv4 address" "$current_gateway")
host_dns=$(prompt "DNS servers for the Pi itself (comma-separated IPv4 addresses)" "1.1.1.1,1.0.0.1")

# Use the same IPv4 parser for the address, gateway and resolver list.
network=$(python3 - "$static_cidr" "$gateway" "$host_dns" <<'PY'
import ipaddress
import sys

cidr, gateway, resolvers = sys.argv[1:]

try:
    _, slash, prefix = cidr.partition("/")
    if not slash or not prefix.isdecimal():
        raise ValueError("Include a numeric CIDR prefix, such as /24.")
    static = ipaddress.IPv4Interface(cidr)
    router = ipaddress.IPv4Address(gateway)
    dns = [ipaddress.IPv4Address(value.strip()) for value in resolvers.split(",")]
    for address in [static.ip, router, *dns]:
        if address.is_unspecified or address.is_multicast or address.is_loopback or address.is_reserved:
            raise ValueError(f"{address} is not a usable LAN or DNS address.")
    if router not in static.network or router == static.ip:
        raise ValueError("The gateway must be a different address in the static IP's subnet.")
    if static.network.prefixlen < 31:
        endpoints = (static.network.network_address, static.network.broadcast_address)
        if static.ip in endpoints or router in endpoints:
            raise ValueError("The static IP and gateway must be usable host addresses.")
    if static.ip in dns:
        raise ValueError("Use an independent DNS resolver for the Pi itself.")
except ValueError as error:
    sys.exit(f"Invalid IPv4 settings: {error}")

print(static, router, ",".join(map(str, dns)))
PY
) || exit 1
read -r static_cidr gateway host_dns <<<"$network"

IFS= read -rsp 'Pi-hole admin password: ' password || die "Password input ended early."
printf '\n' >&2
IFS= read -rsp 'Confirm admin password: ' confirmation || die "Password confirmation ended early."
printf '\n' >&2
[[ -n "$password" ]] || die "Enter a non-empty admin password."
[[ "$password" == "$confirmation" ]] || die "The passwords differ. Run setup again."
unset confirmation

install -d -m 0750 "$INSTALL_DIR"
temp_password=
cleanup() {
    if [[ -n "$temp_password" ]]; then
        rm -f -- "$temp_password"
    fi
}
trap cleanup EXIT

if ! command -v docker >/dev/null; then
    printf 'Installing Docker Engine and the Compose plugin.\n'
    . /etc/os-release
    case "${VERSION_CODENAME:-}" in
        bookworm|trixie) ;;
        *) die "Install Docker Engine and Compose v2 for this OS before running setup." ;;
    esac
    apt-get update
    apt-get install -y --no-remove ca-certificates curl
    if [[ ! -e /etc/apt/sources.list.d/docker.sources && ! -e /etc/apt/sources.list.d/docker.list ]]; then
        install -d -m 0755 /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
        chmod a+r /etc/apt/keyrings/docker.asc
        cat >/etc/apt/sources.list.d/docker.sources <<APT
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $VERSION_CODENAME
Components: stable
Architectures: arm64
Signed-By: /etc/apt/keyrings/docker.asc
APT
    fi
    apt-get update
    apt-get install -y --no-remove docker-ce docker-ce-cli containerd.io docker-compose-plugin
fi

docker compose version >/dev/null || die "Install the Docker Compose v2 plugin for your Docker installation."
systemctl enable --now docker
docker info >/dev/null || die "The local Docker daemon is unavailable."

if [[ "$SCRIPT_DIR" != "$INSTALL_DIR" ]]; then
    install -m 0755 "$SCRIPT_DIR/install.sh" "$INSTALL_DIR/install.sh"
    install -m 0644 "$SCRIPT_DIR/compose.yml" "$INSTALL_DIR/compose.yml"
fi

cd "$INSTALL_DIR"
docker compose config --quiet
docker compose pull
temp_password=$(mktemp .pihole-password.XXXXXX)
printf '%s\n' "$password" >"$temp_password"
unset password
mv -f -- "$temp_password" pihole-password
temp_password=

# Recreate so the running container mounts the new password file.
printf 'Starting Pi-hole and waiting for its DNS health check.\n'
docker compose up -d --force-recreate --wait --wait-timeout 180 || \
    die "Pi-hole did not start. Run 'cd $INSTALL_DIR && sudo docker compose logs --tail=100'."

# Save the profile without reactivating it, so an SSH run can finish.
nmcli connection modify uuid "$profile" \
    connection.autoconnect yes \
    ipv4.method manual \
    ipv4.addresses "$static_cidr" \
    ipv4.gateway "$gateway" \
    ipv4.dns "$host_dns" \
    ipv4.ignore-auto-dns yes \
    ipv4.dad-timeout 3000 || die "Pi-hole is running, but NetworkManager could not save the static settings."

static_ip=${static_cidr%/*}
printf '\nPi-hole is running. Static IPv4 %s saved for %s.\n' "$static_cidr" "$interface"
printf 'Run sudo reboot to activate the saved network settings.\n'
printf 'After reboot, open https://%s/admin/ and use %s as your LAN DNS server.\n' "$static_ip" "$static_ip"
printf 'Deployment directory: %s\n' "$INSTALL_DIR"
