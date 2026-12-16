#!/bin/bash
# Fetch APRS++ crash reports and memory-kill (Jetsam) entries from a USB-connected iPhone.
#
# Usage: tools/crashlogs.sh [days]   (default 2)
#
# Copies APRSpp/APRSWidget .ips crash reports into crashlogs/ (not in git) and prints, for each
# JetsamEvent report of the last [days] days, how much memory APRS++ used and whether iOS killed it.
# Open a copied .ips in Xcode or Console to read it; Xcode symbolicates builds it made.
set -euo pipefail
cd "$(dirname "$0")/.."
DAYS=${1:-2}
OUT=crashlogs
mkdir -p "$OUT"

DEV=$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && /connected/ && /iPhone/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')
[ -n "$DEV" ] || { echo "No connected iPhone found (devicectl list devices)." >&2; exit 1; }

LIST=$(xcrun devicectl device info files --device "$DEV" --domain-type systemCrashLogs 2>/dev/null | awk '{print $1}' | grep -v '^ProxiedDevice' | grep '\.ips$' || true)
SINCE=$(date -v-"$DAYS"d +%Y-%m-%d)

pick() { # files whose name date (YYYY-MM-DD) is on or after $SINCE
    while read -r f; do
        d=$(echo "$f" | grep -oE '20[0-9]{2}-[0-9]{2}-[0-9]{2}' | head -1)
        [ -n "$d" ] && [[ ! "$d" < "$SINCE" ]] && echo "$f"
    done
}

fetch() { local dst="$OUT/$(basename "$1")"; [ -s "$dst" ] || xcrun devicectl device copy from --device "$DEV" --domain-type systemCrashLogs --source "$1" --destination "$dst" -q >/dev/null; echo "$dst"; }

echo "Crash reports (APRSpp, APRSWidget):"
CRASH=$(echo "$LIST" | grep -E '(^|/)APRS(pp|Widget)' | pick || true)
if [ -z "$CRASH" ]; then echo "  none since $SINCE"; else echo "$CRASH" | while read -r f; do echo "  $(fetch "$f")"; done; fi

echo
echo "Memory (Jetsam) reports since $SINCE:"
JETSAM=$(echo "$LIST" | grep 'JetsamEvent' | pick || true)
[ -n "$JETSAM" ] || { echo "  none"; exit 0; }
FILES=$(echo "$JETSAM" | while read -r f; do fetch "$f"; done)
python3 -I - $FILES <<'EOF'
import json, sys, os
for f in sorted(sys.argv[1:], key=os.path.basename):
    try:
        d = json.loads(open(f).read().partition('\n')[2])
    except Exception:
        continue
    pg = d.get('pageSize', 16384)
    for p in d.get('processes', []):
        if p.get('name') in ('APRSpp', 'APRSWidget'):
            mb = p.get('rpages', 0) * pg / 1e6
            mx = p.get('lifetimeMax', 0) * pg / 1e6
            why = p.get('reason')
            mark = '  <-- KILLED: ' + why if why and p['name'] == 'APRSpp' else (f'  (killed: {why})' if why else '')
            print(f"  {os.path.basename(f)[12:29]}  {p['name']:<10} now {mb:6.0f} MB  peak {mx:6.0f} MB{mark}")
EOF
