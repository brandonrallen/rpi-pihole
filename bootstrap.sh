#!/usr/bin/env bash

# Run only after Bash receives the complete function from the download.
main() (
    set -euo pipefail

    if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
        script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
        exec bash "$script_dir/install.sh" "$@"
    fi

    if [[ $EUID -ne 0 ]]; then
        printf '%s\n' 'Run the downloaded bootstrap with sudo bash.' >&2
        exit 1
    fi
    if ! { exec 3<>/dev/tty; } 2>/dev/null; then
        printf '%s\n' 'Run this command from a console or an SSH session with a terminal.' >&2
        exit 1
    fi

    repo_url=https://raw.githubusercontent.com/brandonrallen/rpi-pihole/main
    staging=$(mktemp -d)
    trap 'rm -rf -- "$staging"' EXIT

    printf '%s\n' 'Downloading the Pi-hole installer and Compose file.'
    curl -fsSL --retry 3 "$repo_url/install.sh" -o "$staging/install.sh"
    curl -fsSL --retry 3 "$repo_url/compose.yml" -o "$staging/compose.yml"
    bash "$staging/install.sh" "$@" <&3
)

main "$@"
