#!/bin/bash
# Updates the Ubuntu server's copy of the dashboard (the folder this script is in) from GitHub.
# Never touches calendars.json. The replaced files are kept in .backup/ and put back if the
# updated dashboard doesn't answer.
set -euo pipefail

ARCHIVE=${ARCHIVE:-https://codeload.github.com/theAbominableFox/calendar-wall/tar.gz/refs/heads/main}
SERVICE=calendar-dashboard
PORT=8090

answers() { [ "$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://127.0.0.1:$PORT$1")" = 200 ]; }

healthy() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if answers / && answers /app.js && answers /api/calendars; then return 0; fi
    sleep 1
  done
  return 1
}

# Everything is in a function so bash has read it all before the script replaces itself.
main() {
  cd "$(dirname "$(readlink -f "$0")")"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading from GitHub..."
  curl -fsSL -m 60 -o "$tmp/repo.tar.gz" "$ARCHIVE"
  mkdir "$tmp/new"
  tar -xzf "$tmp/repo.tar.gz" -C "$tmp/new" --strip-components=1
  for f in server.py index.html style.css app.js config.js; do
    [ -s "$tmp/new/$f" ] || { echo "The download has no $f. Nothing was changed."; exit 1; }
  done
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$tmp/new/server.py" \
    || { echo "The downloaded server.py is not valid. Nothing was changed."; exit 1; }

  # Only what the server runs; the Windows launchers and docs stay on GitHub.
  changed=()
  for path in "$tmp"/new/*.{py,html,css,js,sh}; do
    [ -f "$path" ] || continue
    f=$(basename "$path")
    cmp -s "$path" "$f" || changed+=("$f")
  done
  if [ ${#changed[@]} -eq 0 ]; then echo "Already up to date."; exit 0; fi
  echo "Updating: ${changed[*]}"

  restart=no
  case " ${changed[*]} " in *" server.py "*) restart=yes ;; esac
  # Ask for the password before changing anything.
  if [ $restart = yes ]; then sudo -v; fi

  rm -rf .backup
  mkdir .backup
  for f in "${changed[@]}"; do
    if [ -f "$f" ]; then cp -p "$f" .backup/; fi
  done
  # Copy then rename, so a page load never sees a half-written file.
  for f in "${changed[@]}"; do
    cp "$tmp/new/$f" ".$f.new"
    mv "./.$f.new" "$f"
  done
  if [ $restart = yes ]; then sudo systemctl restart "$SERVICE" || true; fi

  if healthy; then
    echo "Updated. Reload the dashboard on each device."
    exit 0
  fi
  echo "The updated dashboard doesn't answer. Putting the previous version back..."
  for f in "${changed[@]}"; do
    if [ -f ".backup/$f" ]; then cp -p ".backup/$f" "$f"; else rm -f "$f"; fi
  done
  if [ $restart = yes ]; then sudo systemctl restart "$SERVICE" || true; fi
  if healthy; then echo "The previous version is running again."
  else echo "It still doesn't answer. See: sudo journalctl -u $SERVICE -n 50"; fi
  exit 1
}

main "$@"
