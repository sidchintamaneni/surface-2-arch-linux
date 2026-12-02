#!/bin/bash
# Forced command for the Surface's SSH key. It can ONLY:
#   get            read cmd.sh
#   put NAME       write out/NAME
#   file NAME      read files/NAME (kernel kits etc.)
B="$HOME/Downloads/surface-bridge"
set -- $SSH_ORIGINAL_COMMAND
ok() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]; }
case "$1" in
  get)  [ -f "$B/cmd.sh" ] && cat "$B/cmd.sh" ;;
  put)  ok "$2" || exit 1; mkdir -p "$B/out"; cat > "$B/out/$2" ;;
  file) ok "$2" && [ -f "$B/files/$2" ] && cat "$B/files/$2" ;;
  *) echo denied >&2; exit 1 ;;
esac
