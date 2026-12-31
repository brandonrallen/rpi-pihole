# Raspberry Pi Pi-hole

Set up Pi-hole on a Raspberry Pi with one bootstrap script, Docker Compose, and a static LAN IPv4 address. This follows the layout of [rpi-omada](https://github.com/brandonrallen/rpi-omada) and deploys to `/opt/rpi-pihole`.

## Fresh installation

1. Flash **Raspberry Pi OS Lite (64-bit)**, Bookworm or Trixie, with Raspberry Pi Imager. Set your username, SSH access, and hostname (for example, `pihole-pi`). Connect the Pi to your LAN. Ethernet is preferable for a DNS server, and an active Wi-Fi connection works too.
2. Pick an unused IPv4 address in your LAN subnet and outside your router's DHCP pool. Note the subnet prefix and router IP. The Pi needs internet access to install Docker and pull the image. The host needs TCP ports 53, 80 and 443 and UDP port 53 available.
3. SSH into the Pi and run the bootstrap from your terminal. This URL requires the repo to be published at `brandonrallen/rpi-pihole` on GitHub with a public `main` branch.

   ```bash
   curl -fsSL https://raw.githubusercontent.com/brandonrallen/rpi-pihole/main/bootstrap.sh | sudo bash
   ```

   For a local checkout, run these commands from the directory that contains `rpi-pihole`. Use your Pi's username and hostname or current DHCP address.

   ```bash
   scp -r rpi-pihole your-user@pihole-pi.local:~/
   ssh your-user@pihole-pi.local
   cd ~/rpi-pihole
   sudo ./install.sh
   ```

4. Enter the LAN interface, static IPv4 address with prefix (for example, `192.168.10.8/24`), gateway and host DNS. Enter and confirm your Pi-hole admin password at the hidden prompts. The bootstrap uses Cloudflare DNS by default for the Pi's own resolver. Pi-hole's upstream DNS is managed separately under **Settings → DNS**.
5. After the script reports success, run `sudo reboot`. The bootstrap saves the static settings to the active NetworkManager profile and keeps the current connection in place until you reboot. Reconnect over SSH using the new IP. If the Pi is unreachable after reboot, use its local console to check the profile with `nmcli connection show` and the assigned address with `ip -4 address`.

## After installation

Open `https://PI-IP/admin/` with the new static IP and sign in with the password you supplied. Pi-hole generates a self-signed certificate by default.

Set the LAN DNS server distributed by your router's DHCP settings to the Pi-hole IP, then reconnect a client or renew its lease. Your router continues serving DHCP. Any alternate DNS server advertised to clients can bypass Pi-hole, including DNS advertised over IPv6. Keep the published DNS and admin ports on your trusted LAN and avoid forwarding them from the internet.

To verify DNS from another device, substitute your Pi's static address below.

```bash
nslookup example.org 192.168.10.8
```

## Useful commands

Run these from the Pi.

```bash
cd /opt/rpi-pihole
sudo docker compose ps
sudo docker compose logs -f
sudo docker compose restart
```

The Compose file pins the Pi-hole image to [2026.12.0](https://github.com/pi-hole/docker-pi-hole/releases/tag/2026.12.0). To upgrade, change the image tag in your repo's `compose.yml`, copy it to `/opt/rpi-pihole/compose.yml`, and run `sudo docker compose pull` followed by `sudo docker compose up -d --wait` from the deployment directory.

To change the password, run `sudo /opt/rpi-pihole/install.sh` again and confirm your saved network values. The installer recreates the container using the new password. The same procedure works to update the saved static IPv4 settings.

## Persistent data

Pi-hole stores its settings and databases in `/opt/rpi-pihole/etc-pihole/`. Container recreation reuses this directory. The bootstrap stores the admin password in a root-only file at `/opt/rpi-pihole/pihole-password` and mounts it into the container as a Compose secret. Keep that file private when backing up or copying the deployment.

Implementation references are available in the [Pi-hole Docker configuration guide](https://docs.pi-hole.net/docker/configuration/), the [Docker Engine installation guide](https://docs.docker.com/engine/install/debian/), and the [Raspberry Pi network configuration guide](https://www.raspberrypi.com/documentation/computers/configuration.html).
