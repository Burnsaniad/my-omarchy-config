// The setup of the optional extras, in a home of its own with a stand-in for
// hyprctl, so nothing of the machine's is touched.

import test from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import {
  mkdtempSync, rmSync, writeFileSync, readFileSync, existsSync, lstatSync, readlinkSync,
  chmodSync, symlinkSync, mkdirSync
} from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ROOT = fileURLToPath(new URL("..", import.meta.url)).replace(/\/$/, "")
const CLI = join(ROOT, "bin/omarchy-notes")
const ID = "rafi.notes"
const BIND = `o.bind("SUPER + ALT + N", "Notes", "omarchy-shell shell toggle ${ID}")`
const ORIGINAL = '-- My bindings\no.bind("SUPER + SHIFT + R", "SSH", "ssh host")\n'

function home(t, { bindings = ORIGINAL, agents = [".claude"], binds = [] } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "notes-setup-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  for (const agent of agents) mkdirSync(join(dir, agent), { recursive: true })
  mkdirSync(join(dir, ".config/hypr"), { recursive: true })
  const file = join(dir, ".config/hypr/bindings.lua")
  if (bindings !== null) writeFileSync(file, bindings)
  const hyprctl = join(dir, "hyprctl")
  writeFileSync(hyprctl, '#!/bin/sh\n[ "$1" = binds ] && printf \'%s\\n\' "$FAKE_BINDS"\nexit 0\n')
  chmodSync(hyprctl, 0o755)
  const env = {
    ...process.env,
    HOME: dir,
    OMARCHY_NOTES_BIN_DIR: join(dir, "bin"),
    OMARCHY_NOTES_HYPRCTL: hyprctl,
    FAKE_BINDS: JSON.stringify(binds)
  }
  delete env.XDG_CONFIG_HOME
  delete env.CLAUDE_CONFIG_DIR
  delete env.CODEX_HOME
  const run = (...args) => spawnSync(CLI, args, { env, encoding: "utf8" })
  return {
    dir,
    file,
    run,
    link: join(dir, "bin/omarchy-notes"),
    skill: (agent) => join(dir, agent, "skills/notes"),
    status: () => JSON.parse(run("setup-status", "--json").stdout),
    states() {
      const report = this.status()
      return [report.cli.state, report.skill.state, report.keybinding.state]
    },
    text: () => readFileSync(file, "utf8")
  }
}

test("setup installs all three, and unsetup puts everything back", (t) => {
  const box = home(t)
  assert.deepEqual(box.states(), ["missing", "missing", "missing"])

  const result = box.run("setup")
  assert.equal(result.status, 0, result.stderr)
  assert.deepEqual(box.states(), ["installed", "installed", "installed"])
  assert.equal(readlinkSync(box.link), CLI)
  for (const agent of [".agents", ".claude"]) {
    assert.equal(readlinkSync(box.skill(agent)), join(ROOT, "skills/notes"))
    assert.ok(existsSync(join(box.skill(agent), "SKILL.md")))
  }
  assert.ok(box.text().startsWith(ORIGINAL))
  assert.ok(box.text().includes(`\n${BIND}\n`))

  assert.equal(box.run("unsetup").status, 0)
  assert.deepEqual(box.states(), ["missing", "missing", "missing"])
  assert.equal(box.text(), ORIGINAL)
})

test("setting up twice adds nothing a second time", (t) => {
  const box = home(t)
  box.run("setup")
  const once = box.text()
  assert.equal(box.run("setup").status, 0)
  assert.equal(box.text(), once)
})

test("one item can be set up on its own", (t) => {
  const box = home(t)
  assert.equal(box.run("setup", "skill").status, 0)
  assert.deepEqual(box.states(), ["missing", "installed", "missing"])
  assert.equal(box.run("setup", "nonsense").status, 2)
})

test("the skill goes only to agents that are there, and the shared folder", (t) => {
  const box = home(t, { agents: [".codex"] })
  box.run("setup", "skill")
  assert.ok(lstatSync(box.skill(".agents")).isSymbolicLink())
  assert.ok(lstatSync(box.skill(".codex")).isSymbolicLink())
  assert.ok(!existsSync(join(box.dir, ".claude")))
  // An agent set up later is noticed.
  mkdirSync(join(box.dir, ".claude"))
  assert.equal(box.status().skill.state, "partial")
})

test("a skill of the same name that is not the plugin's is left alone", (t) => {
  const box = home(t)
  mkdirSync(box.skill(".claude"), { recursive: true })
  writeFileSync(join(box.skill(".claude"), "SKILL.md"), "mine")
  assert.equal(box.run("setup", "skill").status, 1)
  assert.equal(box.status().skill.state, "conflict")
  assert.ok(lstatSync(box.skill(".agents")).isSymbolicLink())
  assert.equal(box.run("unsetup", "skill").status, 0)
  assert.equal(readFileSync(join(box.skill(".claude"), "SKILL.md"), "utf8"), "mine")
})

test("a file or link in the command's place is left alone", (t) => {
  const box = home(t)
  mkdirSync(join(box.dir, "bin"))
  writeFileSync(box.link, "mine")
  assert.equal(box.run("setup", "cli").status, 1)
  assert.equal(box.run("unsetup", "cli").status, 0)
  assert.equal(readFileSync(box.link, "utf8"), "mine")
  rmSync(box.link)
  symlinkSync("/usr/bin/true", box.link)
  assert.equal(box.run("setup", "cli").status, 1)
  assert.equal(readlinkSync(box.link), "/usr/bin/true")
})

test("a link left by a removed copy of the plugin is replaced", (t) => {
  const box = home(t)
  mkdirSync(join(box.dir, "bin"))
  symlinkSync(join(box.dir, "gone", ID, "bin/omarchy-notes"), box.link)
  assert.equal(box.status().cli.state, "stale")
  assert.equal(box.run("setup", "cli").status, 0)
  assert.equal(readlinkSync(box.link), CLI)
})

test("the command run through its own link still finds the plugin", (t) => {
  const box = home(t)
  box.run("setup", "cli")
  const result = spawnSync(box.link, ["setup-status", "--json"], {
    encoding: "utf8",
    env: { ...process.env, HOME: box.dir, OMARCHY_NOTES_BIN_DIR: join(box.dir, "bin") }
  })
  assert.equal(result.status, 0, result.stderr)
  assert.equal(JSON.parse(result.stdout).cli.state, "installed")
})

test("a shortcut something else uses is not taken", (t) => {
  const box = home(t, { binds: [{ modmask: 72, key: "n", description: "Notifications" }] })
  const result = box.run("setup", "keybinding")
  assert.equal(result.status, 1)
  assert.match(result.stderr, /already used by Notifications/)
  assert.equal(box.status().keybinding.usedBy, "Notifications")
  assert.equal(box.text(), ORIGINAL)
})

test("a shortcut written in the file but not loaded yet is not taken", (t) => {
  const bindings = 'o.bind("SUPER + ALT + N", "Mine", "true")\n'
  const box = home(t, { bindings })
  assert.equal(box.status().keybinding.state, "conflict")
  assert.equal(box.run("setup", "keybinding").status, 1)
  assert.equal(box.text(), bindings)
})

test("the user's own binding for the board is theirs to keep", (t) => {
  const bindings = `o.bind("SUPER + SHIFT + M", "Notes", "omarchy-shell shell toggle ${ID}")\n`
  const box = home(t, { bindings })
  const report = box.status().keybinding
  assert.deepEqual([report.state, report.keys], ["custom", "SUPER + SHIFT + M"])
  assert.equal(box.run("setup", "keybinding").status, 0)
  assert.equal(box.run("unsetup", "keybinding").status, 0)
  assert.equal(box.text(), bindings)
})

test("lines added after the shortcut stay when it is removed", (t) => {
  const box = home(t)
  box.run("setup", "keybinding")
  writeFileSync(box.file, box.text() + "\n-- later\n")
  box.run("unsetup", "keybinding")
  assert.equal(box.text(), ORIGINAL + "\n-- later\n")
})

test("a damaged block is left for its owner, not cut to the end of the file", (t) => {
  const bindings = "-- >>> notes (added by omarchy-notes setup)\n" + ORIGINAL
  const box = home(t, { bindings })
  assert.equal(box.status().keybinding.state, "broken")
  assert.equal(box.run("unsetup", "keybinding").status, 1)
  assert.equal(box.text(), bindings)
})

test("a bindings file that is a link stays one", (t) => {
  const box = home(t, { bindings: null })
  const kept = join(box.dir, "dotfiles.lua")
  writeFileSync(kept, ORIGINAL)
  symlinkSync(kept, box.file)
  box.run("setup", "keybinding")
  assert.ok(readFileSync(kept, "utf8").includes(BIND))
  box.run("unsetup", "keybinding")
  assert.ok(lstatSync(box.file).isSymbolicLink())
  assert.equal(readFileSync(kept, "utf8"), ORIGINAL)
})

test("a machine without a bindings file is not given one", (t) => {
  const box = home(t, { bindings: null })
  assert.equal(box.status().keybinding.state, "unavailable")
  assert.equal(box.run("setup", "keybinding").status, 1)
  assert.ok(!existsSync(box.file))
})
