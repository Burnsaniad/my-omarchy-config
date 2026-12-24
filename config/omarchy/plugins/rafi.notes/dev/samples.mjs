// Sample notes for the development preview, so the board can be looked at
// with something on it. Development only: the shell never loads this file.

// The notes a scene starts with, as the store's addNote takes them.
function notesFor(scene) {
  // "welcome" adds none: its notes are the ones of a new installation.
  if (scene === "empty" || scene === "welcome") return []
  // The longest note there can be, in one unbroken word: the slowest to lay out.
  // The longest a note can be, as one word and as thousands of list items.
  if (scene === "huge") return [{ body: "a".repeat(20000), color: "yellow" }, { body: "- [ ] a\n".repeat(2500), color: "blue" }]
  // The notes of the pictures in the README and the listing: each shows off a
  // part of the plugin, in the Markdown it is about.
  if (scene === "showcase") {
    return [
      { body: "# Notes\nYour personal sticky notes.\n\n- [x] Markdown, rendered\n- [x] Keyboard first\n- [x] Terminal and agents\n- [ ] Your next idea", color: "yellow", pinned: true },
      { body: "## From any terminal\n```bash\nomarchy-notes add \"Buy milk\"\nomarchy-notes search release\nomarchy-notes append <id> \"- [ ] Tag\"\ngit log --oneline -5 | omarchy-notes add\n```\nScript it, pipe into it, or hand it to an agent.", color: "charcoal", pinned: true, size: "wide" },
      { body: "## Keys like tmux\n`CTRL` + `SPACE`, then\n\n| Key | Does |\n| --- | --- |\n| `c` | New note |\n| `/` | Search |\n| `p` | Pin |\n| `?` | All keys |", color: "blue" },
      { body: "## Ask your agent\n> Put the decisions from this call in Notes.\n\nIt keeps notes **short** and asks before deleting.", color: "purple" },
      { body: "## Release sync · 12 Dec\n**Decided:** ship on *Friday*.\n\n- [x] Freeze features\n- [ ] Write the changelog\n- [ ] ~~Wait for next week~~", color: "green" },
      { body: "## Real Markdown\n**Bold**, *italic*, ~~gone~~, `code` and [links](https://omarchy.org).\n\n1. Click a box to tick it\n2. Click a note to edit it", color: "pink" },
      { body: "## Weekend\n- [x] Coffee beans\n- [ ] Limes and basil\n- [ ] Call mum\n\n---\n*Dinner: homemade ramen*", color: "orange" },
      { body: "## Yours alone\nA file on your machine.\n\n- No account, no cloud\n- No telemetry", color: "gray" }
    ]
  }
  if (scene === "write") {
    return [
      { body: "Ship the build\n\n- [x] Write the plugin\n- [ ] Post it\n- Review *the notes*", color: "yellow", pinned: true },
      { body: "# Today\n\nA heading, then a paragraph long enough to wrap over two or three lines when the note is narrow, the way most notes are.\n\n> Quote something worth keeping.", color: "blue", pinned: false },
      { body: "```bash\nomarchy-notes list\nomarchy-notes add \"Milk\"\n```\n\nThen `omarchy-notes show <id>`.", color: "charcoal", pinned: false }
    ]
  }
  return [
    { body: "# Release day\n\nShip **the build**, review *the notes*, and ~~skip lunch~~.\n\n- [x] Write the plugin\n- [ ] Post it to the marketplace\n- Tell [Omarchy](https://omarchy.org) about it", color: "yellow", pinned: true },
    { body: "## Commands\n\n```bash\nomarchy-notes list\nomarchy-notes add \"Milk\"\nomarchy-notes show <id>\n```\n\nEverything the panel does, from any terminal.", color: "charcoal", pinned: true },
    { body: "A plain note: a phone number, a door code, the name of a song. Nothing to render, and that is fine.", color: "pink", pinned: false, size: "wide" },
    { body: "## Palette\n\n| Slot | Paper | Ink |\n| --- | --- | --- |\n| yellow | #fff176 | #262626 |\n| blue | #a5d8ff | #262626 |\n| charcoal | #3b3b3b | #f2f2f2 |\n\nText colors are chosen by contrast.", color: "blue", pinned: false },
    { body: "Ideas\n\n1. A timer on a note\n2. Drag a note to another spot\n3. `Ctrl+K` to jump\n   - maybe\n4. Sync? No.", color: "green", pinned: false },
    { body: "- [ ] Dentist\n- [x] Renew the passport\n- [ ] Fix the bike\n- [ ] Call mum\n- [ ] Read *Dune* again\n- [ ] Water the plants\n- [ ] Book the train\n- [x] Backup the laptop", color: "orange", pinned: false },
    { body: "A link that is not one: [x](javascript:alert(1)), an image that never loads: ![img](file:///etc/passwd), and raw <b>tags</b> that stay as typed.", color: "purple", pinned: false },
    { body: "Bought\n\n- coffee\n- bread\n- *two* limes\n\nNeed\n\n- courage\n\nSomeday\n\n- a longer note, to see what the board does with one", color: "gray", pinned: false }
  ]
}

export function seed(store, scene) {
  var added = []
  var notes = notesFor(scene)
  for (var i = notes.length - 1; i >= 0; i--) {
    added.unshift(store.addNote({
      body: notes[i].body,
      color: notes[i].color,
      pin: notes[i].pinned === true,
      size: notes[i].size || "narrow",
      focus: false
    }))
  }
  return added
}
