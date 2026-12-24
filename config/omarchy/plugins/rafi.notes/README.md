# Notes

**AI-friendly sticky notes for [Omarchy](https://omarchy.org). Tell your coding agent to write it down, and it lands on your desktop.**

Notes is a board of Markdown notes behind one icon in your bar. It comes with a command line and a ready-made agent skill, so you and your AI work on the same notes: your agent captures decisions, to-dos and snippets, and you read, tick and edit them on a board that floats over your desktop.

![The Notes board with eight colored notes](preview.webp)

## Made for working with AI

Say it in your own words, in any language:

- "Put the decisions from this transcript in Notes."
- "Make a sticky note with the steps we just agreed on."
- "What is on my notes board about the release?"
- "Add 'update the changelog' to my release note."

What makes that work:

- **A ready-made agent skill.** One click teaches your agent the commands and good habits: short notes, add to an existing note rather than make a duplicate, and ask before deleting. It installs into `~/.agents/skills`, and for Claude Code, Codex and Pi if you have them.
- **A complete command line.** Add, search, read, append, change and delete, with `--json` output and pipes. Any agent or script that can run a command can use it.
- **Plain Markdown in and out.** What the agent writes is what you see: headings, task lists, tables and code, rendered.
- **No lock-in and no extra service.** The plugin includes no model, needs no API key and makes no network requests. You bring the agent you already use.

An agent you let read your notes sends what it reads to its model provider, as with any file you hand it. The notes themselves stay on your machine.

## And a great notes board

- **Real Markdown on every note.** Headings, bold, italic, strikethrough, lists, quotes, code blocks, tables, rules and web links. Click to edit the source.
- **Checklists that work.** Tick a task right on the board.
- **Keyboard first.** A `CTRL + SPACE` prefix, as in a terminal multiplexer, with an on-screen hint and a built-in cheatsheet. The mouse works just as well.
- **Yours to style.** Four palettes, your own colors and font, and how see-through the board is.
- **Private.** One file on your machine. No account, no cloud, no telemetry.
- **Light.** Nothing runs on a timer while the board is closed.

Also: search as you type, pin notes to the top, make a note span two columns, notes saved as you write, and an interface that follows your Omarchy theme and language (English and Indonesian included).

## Contents

- [Install](#install)
- [Set up](#set-up)
- [Command line](#command-line)
- [Using the board](#using-the-board)
- [Key bindings](#key-bindings)
- [Markdown](#markdown)
- [Settings](#settings)
- [Your data](#your-data)
- [Requirements](#requirements)
- [Update and remove](#update-and-remove)
- [Development](#development)
- [Forks and contributions](#forks-and-contributions)

## Install

Enable the plugin and place it on the bar:

```bash
omarchy plugin enable rafi.notes
omarchy bar put rafi.notes --section right
```

The widget works with a horizontal or a vertical bar.

On a new installation the board starts with three short notes: a welcome, how to set up the extras, and the main key bindings. Delete them when you have read them; they do not come back, and an update never adds them to a board you already have.

## Set up

Three optional extras connect the board to your agent, terminal and keyboard. Nothing is installed until you ask: open the board, press the settings button and, under **Integrations**, press **Set up all** or **Install** on the ones you want.

| Extra | What you get | What it changes |
| --- | --- | --- |
| Command line | `omarchy-notes` in any terminal | Creates one link, `~/.local/bin/omarchy-notes` |
| Agent skill | Your coding agent knows your notes | Creates a link named `notes` in `~/.agents/skills`, and in the `skills` folder of Claude Code, Codex and Pi if you have them |
| Keyboard shortcut | `SUPER + ALT + N` opens the board | Adds three marked lines to `~/.config/hypr/bindings.lua`, after copying it to `bindings.lua.notes.bak` |

The same from a terminal, for all three or only those you name (`cli`, `skill`, `keybinding`):

```bash
notes=~/.config/omarchy/plugins/rafi.notes/bin/omarchy-notes
$notes setup cli skill
$notes setup-status
$notes unsetup skill
```

A file, skill or shortcut that is already there and was not made by this plugin is never replaced. **Remove** and `unsetup` take out only what setup put in.

### Agent skill

With the skill installed, just ask. If your agent does not see it, start a new session. For an agent that does not load skills from these folders, point it at `skills/notes/SKILL.md`.

The skill is a set of instructions, not a restriction: an agent that can run commands as you can read and change every note.

### Keyboard shortcut

The shortcut is `SUPER + ALT + N`, listed with your other bindings under `SUPER + K`. If something else uses it, nothing is changed; add a binding with a free shortcut to `~/.config/hypr/bindings.lua` yourself:

```lua
o.bind("SUPER + SHIFT + M", "Notes", "omarchy-shell shell toggle rafi.notes")
```

## Command line

Everything an agent can do, you and your scripts can do too. The command ships inside the plugin; [setup](#set-up) puts it on your `PATH`.

```bash
omarchy-notes add "Buy milk" --color pink
git log --oneline -5 | omarchy-notes add --pin
id=$(omarchy-notes add "# Today")
omarchy-notes append "$id" "- [ ] Call the bank"
omarchy-notes search release
omarchy-notes list --json | jq -r '.[] | select(.pinned) | .id'
omarchy-notes show "$id" > today.md
```

### Commands

```text
omarchy-notes list [--json]               Every note: id, color and first line
omarchy-notes search <words> [--json]     The notes that hold every one of the words
omarchy-notes show <id> [--json]          One note's Markdown
omarchy-notes add [text] [options]        A new note; text may come from a pipe
omarchy-notes set <id> [text] [options]   Change a note
omarchy-notes append <id> <text>          Add lines to the end of a note
omarchy-notes edit <id>                   Edit a note in $VISUAL or $EDITOR
omarchy-notes pin <id> | unpin <id>       Keep a note at the top, or let it go
omarchy-notes rm <id>...                  Delete notes
omarchy-notes open [id] | close | toggle  Control the board
omarchy-notes status                      Whether the plugin is running
omarchy-notes setup | unsetup [name]...   Add or remove the integrations
omarchy-notes setup-status [--json]
```

Options of `add` and `set`:

| Option | Meaning |
| --- | --- |
| `-c`, `--color <name>` | `yellow`, `pink`, `blue`, `green`, `orange`, `purple`, `gray`, `charcoal` |
| `-p`, `--pin` / `--unpin` | Pin to the top, or not |
| `-w`, `--wide` / `--narrow` | Span two columns, or one |
| `-o`, `--open` | Bring the note up on the board |
| `-` | Read the text from standard input |

An id can be shortened to any start of it that only one note has. `list` gives the first line of each note; `show` gives the whole text. The command talks to the running shell, so the shell must be up and the plugin enabled.

The command hands a note's text to the shell in a file in `$XDG_RUNTIME_DIR` that only you can read, never as an argument of another process. Text you type as an argument of the command itself can be seen by other programs while it runs, so pipe anything private.

## Using the board

| Action | How |
| --- | --- |
| Open the board | Click the bar icon |
| Close it | `Esc`, the close button, or click an empty spot |
| New note | **New note**, or middle-click the bar icon |
| Edit a note | Click its text |
| Finish editing | `Esc`, or click elsewhere |
| Tick a task | Click its checkbox |
| Find a note | Type in the search field: the notes with every word stay |
| See the key bindings | The round **?** button |

Hover a note for its buttons: pin, color, wide or narrow, show the source and delete. While you edit, they change to bold, italic, checklist, bullet list and code.

Notes are saved as you type. A note holds up to 20,000 characters, and the board up to 500 notes.

## Key bindings

Press the prefix, `CTRL + SPACE`, release it, then press one key, as in Herdr or tmux. While it waits, a strip at the bottom of the screen shows the choices you need most: `c` new note, `/` search, `s` settings, `?` cheatsheet and `esc` to cancel.

The prefix works while you are writing too, so you can pin or recolor a note without leaving it. "The note" is the one being written, or the one selected on the board.

| After the prefix | Does |
| --- | --- |
| `c` | New note |
| `/` | Search |
| `e` | Edit the note, or finish |
| `p` | Pin or unpin it |
| `z` | Wide or narrow |
| `m` | Show its source or the rendered note |
| `1` … `8` | Color: yellow, pink, blue, green, orange, purple, gray, charcoal |
| `x` | Delete it; press `x` again to confirm |
| `s` | Settings |
| `?` | Cheatsheet |
| `q` | Close the board |
| `Esc` | Cancel |

Without the prefix:

| On the board | Does |
| --- | --- |
| Arrow keys or `h` `j` `k` `l` | Select a note |
| `Enter` | Edit it |
| `/` or `Ctrl+F` | Search |
| `Ctrl+N` | New note |
| `Delete` or `x`, twice | Delete it |
| `?` | Cheatsheet |
| `Esc` | Back, or close |

| While writing | Does |
| --- | --- |
| `Ctrl+B` | Bold |
| `Ctrl+I` | Italic |
| `Ctrl+E` or `Esc` | Finish |

You do not have to remember any of it: `CTRL + SPACE` then `?`, or the **?** button, shows the whole list in a cheatsheet over the board.

To open and close the board from anywhere, set up the `SUPER + ALT + N` [shortcut](#keyboard-shortcut).

### Another prefix

Add `prefix` to the widget's entry in `~/.config/omarchy/shell.json`. It needs `ctrl` or `alt`, with a letter, a digit or `space`:

```json
{ "id": "rafi.notes", "prefix": "ctrl+b" }
```

The prefix takes the place of whatever that combination did while writing: with `ctrl+b`, bold is left to its button.

## Markdown

Type this in a note:

````markdown
# Release sync
**Decided:** ship on *Friday*.

- [x] Freeze features
- [ ] Write the changelog
- [ ] ~~Wait for next week~~

> Done is better than perfect.

| Service | Port |
| --- | --- |
| web | 3000 |

```bash
make release
```

Notes live at [omarchy.org](https://omarchy.org).
````

Click elsewhere and it is rendered, with boxes you can tick. Raw HTML and images are not rendered: they stay as the text you typed. Only `http` and `https` links open, and only when clicked. To see every note as typed, turn **Render Markdown** off in the settings.

## Settings

Press the settings button on the board, or `CTRL + SPACE` then `s`. A sample note shows each change as you make it:

- **Colors:** the Pastel, Paper, Vivid and Dusk palettes, your own background and text color for any of the eight note colors, the color new notes get, or one color for all.
- **Text:** font, size, and Markdown rendered or as typed.
- **Notes and board:** corner rounding, shadow and how see-through the board is.
- **Integrations:** install or remove the command line, the agent skill and the keyboard shortcut.

Changes apply at once. The sliders change only when clicked or dragged, never by scrolling past them. Settings are saved with the widget's entry in `~/.config/omarchy/shell.json`:

| Setting | Key | Default |
| --- | --- | --- |
| Color preset: `pastel`, `paper`, `vivid`, `dusk` | `palette` | `pastel` |
| Your own paper and text colors | `colors` | `{}` |
| Color of new notes; `auto` takes the colors in turn | `defaultColor` | `auto` |
| One color for every note | `singleColor` | `false` |
| Font; empty is a sans-serif font of your system | `fontFamily` | `""` |
| Text size, 10 to 28; 0 is the default size | `fontSize` | `0` |
| Render Markdown | `markdown` | `true` |
| Corner rounding, 0 to 24; -1 follows the theme | `cornerRadius` | `14` |
| Shadow, 0 to 0.6 | `shadow` | `0.18` |
| How solid the board's background is, 0.2 to 1 | `backdrop` | `0.72` |
| [Prefix](#another-prefix) of the key bindings; not on the settings view | `prefix` | `ctrl+space` |

To change one by hand, add it to the entry:

```json
{ "id": "rafi.notes", "palette": "dusk", "fontSize": 14 }
```

Code in a rendered note keeps the system monospace font.

## Your data

Notes are in `$XDG_DATA_HOME/omarchy-notes/notes.json`, which is `~/.local/share/omarchy-notes/notes.json` unless you changed it. The folder is readable by your user only (`0700`) and the file too (`0600`). Both have to be real: if the folder or the file is a symbolic link, the plugin leaves it alone and says so. They are not encrypted, and any program running as your user can read and change notes, either from the file or through the shell's IPC, so do not keep passwords in them.

If the file cannot be read as notes, or is not safely yours, the board says why and leaves it untouched.

## Requirements

- Omarchy with the Quickshell-based shell (developed and tested on 4.6)
- `jq` and `omarchy-shell`, both part of Omarchy, for the command line
- A Nerd Font for the icons, which Omarchy installs
- For the AI features, a coding agent of your choice. The plugin includes no model and needs no API key

### Older computers

The board is built the first time you open it and kept for the next time, and a note's buttons are built when you first use them. The part most worth turning down is the blur behind the board: set **Board background** to 100% in the settings and no blur is asked for.

## Remove

Removing the plugin does not undo the [integrations](#set-up), so take them out first:

```bash
~/.config/omarchy/plugins/rafi.notes/bin/omarchy-notes unsetup
omarchy plugin remove rafi.notes
```

Your notes stay where they are. Delete `~/.local/share/omarchy-notes/` to remove them too.

## Development

Link a checkout into the plugin folder, then enable it:

```bash
ln -s "$PWD" ~/.config/omarchy/plugins/rafi.notes
omarchy-shell shell rescanPlugins
omarchy plugin enable rafi.notes
```

Checks:

```bash
node --test tests/*.test.mjs     # logic and command line (needs Node.js and jq)
omarchy plugin validate .
dev/preview.sh board             # render the board to an image, off screen
dev/preview.sh edit              # check that editing a note keeps its text
dev/preview.sh keys              # check the key bindings and the sliders
dev/preview.sh welcome           # the notes a new installation starts with
```

`dev/preview.sh --help` lists every scene. Pure logic lives in `lib/`, shared QML in `components/` and the agent skill in `skills/`. `scripts/integrations.sh` installs and removes the optional extras. `scripts/prepare-storage.sh` makes the notes folder private before first use, and `Store.qml` is the only thing that saves notes. The notes of a new installation are `welcome.json`. The notes in `preview.webp` are the `showcase` scene of `dev/samples.mjs`.

## License

MIT
