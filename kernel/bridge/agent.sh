#!/bin/bash
# Runs on the Surface (as root, via surface-bridge.service). Polls the host for cmd.sh over SSH,
# runs each new command once (by "# id=N" header), and sends the output back.
. /etc/surface-bridge.conf   # MAC=user@host
S="ssh -i /root/.ssh/bridge_ed25519 -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new $MAC"
last=""
while sleep 3; do
  $S get > /tmp/bridge.cmd 2>/dev/null || continue
  id=$(sed -n 's/^# id=//p;q' /tmp/bridge.cmd)
  [ -n "$id" ] && [ "$id" != "$last" ] || continue
  last=$id
  { timeout 3600 bash /tmp/bridge.cmd; echo "[exit $?]"; } > /tmp/bridge.out 2>&1
  $S put "$id.out" < /tmp/bridge.out
done
