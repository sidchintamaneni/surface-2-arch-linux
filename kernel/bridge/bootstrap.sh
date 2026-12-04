#!/bin/bash
# Install the bridge agent on the Surface (run as root):  bootstrap.sh user@host [keyfile]
# The host side needs gate.sh as the forced command for this key in ~/.ssh/authorized_keys:
#   command="/path/to/gate.sh",no-pty,no-port-forwarding ssh-ed25519 AAAA...
set -e
HOST=${1:?usage: bootstrap.sh user@host [keyfile]}; KEY=${2:-/home/alarm/bridge_ed25519}
HERE=$(cd "$(dirname "$0")" && pwd)
install -d -m700 /root/.ssh
install -m600 "$KEY" /root/.ssh/bridge_ed25519
echo "MAC=$HOST" > /etc/surface-bridge.conf
install -m755 "$HERE/agent.sh" /usr/local/bin/surface-bridge
install -m644 "$HERE/surface-bridge.service" /etc/systemd/system/surface-bridge.service
systemctl daemon-reload && systemctl enable --now surface-bridge
ssh -i /root/.ssh/bridge_ed25519 -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$HOST" get >/dev/null \
  && echo "BRIDGE OK" || echo "BRIDGE FAILED"
