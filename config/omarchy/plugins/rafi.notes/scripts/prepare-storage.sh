#!/usr/bin/env bash
# Run once, before the plugin reads or writes a note.
#
# Notes can hold anything, so only their owner may read them, and the plugin
# must not be led into writing them somewhere else. This brings the folder and
# the file to that state, or says why it cannot.
#
# Usage: prepare-storage.sh <folder>
# Prints "ready", or one line saying why the folder must be left alone.

umask 077
folder=${1:-}
notes=$folder/notes.json
welcome=$(dirname -- "${BASH_SOURCE[0]}")/../welcome.json

stop() {
  printf '%s\n' "$1"
  exit 1
}

[[ -n $folder ]] || stop "no notes folder was named"
# Asked before anything touches the folder: a link here would take the change of
# mode, and every later save, to whatever it points at.
[[ ! -L $folder ]] || stop "the notes folder is a symbolic link"
mkdir -p -- "$folder" 2>/dev/null || stop "the notes folder could not be created"
[[ -O $folder ]] || stop "the notes folder belongs to another account"
chmod 700 -- "$folder" || stop "the notes folder could not be made private"

# Asked first, for the same reason: every test below would follow a link.
[[ ! -L $notes ]] || stop "notes.json is a symbolic link"

if [[ -e $notes ]]; then
  [[ -f $notes ]] || stop "notes.json is not a regular file"
  [[ -O $notes ]] || stop "notes.json belongs to another account"
  chmod 600 -- "$notes" || stop "notes.json could not be made private"
else
  # A new installation starts with the notes of welcome.json. Written here,
  # private from the first byte: a save that replaces a file keeps the mode the
  # file had.
  cat -- "$welcome" > "$notes" || stop "notes.json could not be created"
fi

printf 'ready\n'
