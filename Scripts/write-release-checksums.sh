#!/bin/sh
set -eu

usage() {
    printf 'Usage: %s RELEASE_DIRECTORY APP.dmg APP.zip IMPORT.shortcut\n' "$0" >&2
    exit 2
}

[ "$#" -eq 4 ] || usage
directory=$1
shift
case "$directory" in
    /*) ;;
    *) directory="./$directory" ;;
esac
case "$1" in *.dmg) ;; *) usage ;; esac
case "$2" in *.zip) ;; *) usage ;; esac
case "$3" in *.shortcut) ;; *) usage ;; esac
CDPATH='' cd "$directory"
for artifact do
    case "$artifact" in
        */*|-*|*[![:print:]]*) usage ;;
    esac
    if [ ! -f "$artifact" ] || [ ! -s "$artifact" ]; then
        printf 'Missing or empty release artifact: %s\n' "$artifact" >&2
        exit 1
    fi
done
tmp=$(mktemp .SHA256SUMS.XXXXXXXX)
trap 'rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
shasum -a 256 "$@" > "$tmp"
shasum -a 256 -c "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" SHA256SUMS.txt
