#!/bin/bash
# Following upstream APRS++ releases. The releases live in a local git repo (one commit and tag per source
# tarball); docs/upstream-map.md says where each upstream file ended up in this port.
#
#   tools/upstream.sh import <tarball>    add a release (aprsplus-<version>-source.tar.gz) as commit + tag v<version>
#   tools/upstream.sh changes [from] [to] changed upstream files and the files here to check
#                                         (default: from the "Ported:" line of the map to the newest tag)
#   tools/upstream.sh diff [from] [to] [path...]   the upstream diff itself (paths as in the upstream repo)
#   tools/upstream.sh check [tag]         every upstream file is in the map, every file the map names exists
#
# The repo is ../upstream/aprsplus next to this one; set UPSTREAM to use another.
set -euo pipefail

HERE=$(cd "$(dirname "$0")/.." && pwd)
UP=${UPSTREAM:-$(cd "$HERE/.." && pwd)/upstream/aprsplus}
MAP="$HERE/docs/upstream-map.md"

die() { echo "upstream.sh: $*" >&2; exit 1; }
[ "${1:-}" = import ] || [ -d "$UP/.git" ] || die "no upstream repo at $UP"

newest() { git -C "$UP" tag -l 'v*' --sort=-version:refname | head -1; }
ported() { sed -n 's/^Ported: *//p' "$MAP" | head -1; }

# Reads git paths on stdin and prints "<status> <path>\t<port>" using the map's tables.
lookup() {
    awk -F'|' -v map="$MAP" '
        BEGIN {
            while ((getline line < map) > 0) {
                if (line !~ /^\| `/) continue
                split(line, f, "|"); k = f[2]; v = f[3]
                gsub(/^ *`|` *$/, "", k); gsub(/^ +| +$/, "", v)
                port[k] = v
            }
        }
        function short(p) {
            sub(/^core\/src\/main\/kotlin\/com\/michael\/aprs\/core\//, "core/", p)
            sub(/^core\/src\/test\/kotlin\/com\/michael\/aprs\/core\//, "core-test/", p)
            sub(/^app\/src\/main\/java\/com\/michael\/aprs\//, "app/", p)
            sub(/^app\/src\/test\/java\/com\/michael\/aprs\//, "app-test/", p)
            return p
        }
        {
            split($0, a, "\t"); st = a[1]; path = a[2]; k = short(path)
            if (k in port) { print st "\t" k "\t" port[k]; next }
            best = ""
            for (d in port) if (d ~ /\/$/ && (index(k, d) == 1 || index(path, d) == 1) && length(d) > length(best)) best = d
            if (best != "") print st "\t" k "\t" port[best]
            else print st "\t" k "\tNOT IN THE MAP: add a row to docs/upstream-map.md"
        }'
}

cmd=${1:-changes}; shift || true
case "$cmd" in
import)
    tb=${1:?tarball}; [ -f "$tb" ] || die "no file $tb"
    v=$(basename "$tb" | sed -n 's/^aprsplus-\(.*\)-source\.tar\.gz$/\1/p'); [ -n "$v" ] || die "name the tarball aprsplus-<version>-source.tar.gz"
    git -C "$UP" rev-parse -q --verify "refs/tags/v$v" >/dev/null 2>&1 && die "v$v is already imported"
    [ -d "$UP/.git" ] || { mkdir -p "$UP"; git -C "$UP" init -q -b main; }
    [ -z "$(git -C "$UP" status --porcelain)" ] || die "$UP has uncommitted changes"
    top=$(tar tzf "$tb" | head -1 | cut -d/ -f1)
    [ "$top" = "aprsplus-$v" ] || die "unexpected top folder '$top' in the tarball"
    find "$UP" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
    tar xzf "$tb" -C "$UP" --strip-components=1
    git -C "$UP" add -A -f
    git -C "$UP" -c user.name="Michael N4MAH (import)" -c user.email="noreply@aprs.linology.tech" \
        commit -q -m "APRS++ $v (source tarball $(basename "$tb") from aprs.linology.tech)"
    git -C "$UP" tag "v$v"
    echo "Imported v$v. Changes since the ported version:"; echo
    "$0" changes
    ;;
changes)
    from=${1:-$(ported)}; to=${2:-$(newest)}
    [ "$from" = "$to" ] && { echo "Up to date: the port follows $from, the newest upstream release."; exit 0; }
    echo "Upstream $from -> $to"
    git -C "$UP" diff --stat=100 "$from" "$to" | tail -1; echo
    list=$(git -C "$UP" diff --name-status "$from" "$to" | awk -F'\t' '{ print $1 "\t" $NF }' | lookup)
    echo "$list" | awk -F'\t' '{ printf "%-2s %-42s %s\n", substr($1,1,1), $2, $3 }'
    echo
    echo "$list" | cut -f2 | grep -q '^core' && echo "core/ changes are shared code: port them first, run swift test, and tell Michael about any fix made here."
    echo "When done, set \"Ported: $to\" in docs/upstream-map.md."
    ;;
diff)
    from=${1:-$(ported)}; to=${2:-$(newest)}; shift 2 2>/dev/null || shift $#
    git -C "$UP" diff "$from" "$to" -- "$@"
    ;;
check)
    tag=${1:-$(newest)}; bad=0
    missing=$(git -C "$UP" ls-tree -r --name-only "$tag" | awk '{ print "-\t" $0 }' | lookup | grep "NOT IN THE MAP" || true)
    [ -z "$missing" ] || { echo "Upstream files at $tag without a row:"; echo "$missing" | cut -f2; bad=1; }
    while IFS= read -r f; do
        [ -e "$HERE/$f" ] || { echo "The map names $f, which doesn't exist here."; bad=1; }
    done < <(grep '^| `' "$MAP" | cut -d'|' -f3 | grep -v '^ *-' | tr ',' '\n' | sed -E 's/\(.*//; s/;.*//; s/^ +| +$//g' | grep -E '^(App|Sources|Tests|Shared|Widget|docs)/|\.(md|yml)$|^LICENSE$|^NOTICE$' | sort -u)
    [ $bad = 0 ] && echo "Map OK: all upstream files at $tag are covered and every file it names exists."
    exit $bad
    ;;
*) sed -n '2,12p' "$0"; exit 1 ;;
esac
