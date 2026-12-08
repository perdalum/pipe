#!/bin/zsh -f
# Run from a terminal to copy its exported PATH into a new Pipe configuration.
set -eu
destination=${1:-$HOME/.piperc}
if [[ -e $destination || -L $destination ]]; then
    print -u2 -r -- "Keeping existing file: $destination"
    exit 0
fi

umask 077
temporary=$(/usr/bin/mktemp "${destination}.XXXXXX")
trap '/bin/rm -f -- "$temporary"' EXIT
{
    print -r -- '# Pipe reads this file before each command.'
    print -r -- '# Search these directories first, then the PATH inherited by the app.'
    print -r -- 'typeset -U path PATH'
    print -r -- 'path=('
    for directory in "${path[@]}"; do
        print -r -- "  ${(qq)directory}"
    done
    print -r -- '  "${path[@]}"'
    print -r -- ')'
    print -r -- 'export PATH'
    /bin/cat <<'CONFIG'

# Uncomment to preserve the final newline in Pipe output. The default removes one.
# PIPE_PRESERVE_TRAILING_NEWLINE=1

# Aliases and functions can read the selection on standard input.
alias words='wc -w'

upper() {
    tr '[:lower:]' '[:upper:]'
}
CONFIG
} > "$temporary"

# A hard link publishes the complete file and preserves any concurrently created one.
/bin/ln -h "$temporary" "$destination"
