#!/bin/bash
set -euo pipefail

operation="$1"
account_uid="$2"
if [[ "$EUID" != 0 || ! "$account_uid" =~ ^[1-9][0-9]*$ ]]; then
    echo 'Could not verify the macOS account for the Stream Smoothing rule.' >&2
    exit 1
fi

directory='/private/etc/sudoers.d'
rule="$directory/steadyplay-$account_uid"
header="# Managed by SteadyPlay for uid $account_uid"
entry="#$account_uid ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 up, /sbin/ifconfig awdl0 down"

if [[ "$operation" != add && "$operation" != remove ]]; then
    exit 2
fi

if [[ "$operation" == add ]]; then
    if ! /usr/bin/grep -Eq '^[[:space:]]*[#@]includedir[[:space:]]+"?(/private)?/etc/sudoers\.d/?"?([[:space:]]|$)' /etc/sudoers; then
        echo 'This Mac uses a custom sudo configuration. Setup needs its sudoers.d include.' >&2
        exit 1
    fi
    if [[ ! -d "$directory" ]]; then
        /bin/mkdir -m 0755 -- "$directory"
    fi
elif [[ ! -e "$rule" && ! -L "$rule" ]]; then
    exit 0
fi
permissions="$(/usr/bin/stat -f '%Lp' "$directory")"
if [[ -L "$directory" || "$(/usr/bin/stat -f '%u' "$directory")" != 0 ]] ||
   (( (8#$permissions & 022) != 0 )); then
    echo 'The sudoers.d directory needs to be root-owned and writable only by root.' >&2
    exit 1
fi
if [[ "$operation" == remove ]]; then
    if [[ -L "$rule" || ! -f "$rule" || "$(/usr/bin/stat -f '%u' "$rule")" != 0 ]] ||
       ! printf '%s\n' "$header" "$entry" | /usr/bin/cmp -s "$rule" -; then
        echo "The file at $rule does not match the Stream Smoothing rule SteadyPlay installs." >&2
        exit 1
    fi
    /bin/rm -- "$rule"
    exit 0
fi

if ! /usr/sbin/visudo -c; then
    echo 'Fix the sudoers issue printed above, then retry permission setup.' >&2
    exit 1
fi
candidate="$(/usr/bin/mktemp "$directory/.steadyplay.XXXXXX")"
trap '/bin/rm -f -- "$candidate"' EXIT
printf '%s\n' "$header" "$entry" > "$candidate"
/usr/sbin/chown root:wheel "$candidate"
/bin/chmod 0440 "$candidate"
/usr/sbin/visudo -c -f "$candidate"

if [[ -e "$rule" || -L "$rule" ]]; then
    if [[ -L "$rule" ]] || ! /usr/bin/cmp -s "$rule" "$candidate"; then
        echo "A different Stream Smoothing rule already exists at $rule." >&2
        exit 1
    fi
else
    /bin/mv -- "$candidate" "$rule"
    if ! /usr/sbin/visudo -c; then
        /bin/rm -f -- "$rule"
        echo 'The new Stream Smoothing rule failed validation and was removed.' >&2
        exit 1
    fi
fi
