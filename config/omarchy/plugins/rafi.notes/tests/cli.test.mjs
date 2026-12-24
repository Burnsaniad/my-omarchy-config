// The command line, run against a stand-in for omarchy-shell that records its
// arguments and the request file they name, and answers with whatever the test
// asks for.

import test from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { mkdtempSync, mkdirSync, readdirSync, rmSync, symlinkSync, writeFileSync, readFileSync, existsSync, chmodSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const CLI = fileURLToPath(new URL("../bin/omarchy-notes", import.meta.url))

const FAKE_SHELL = `#!/bin/sh
printf '%s\\0' "$@" > "$FAKE_LOG"
printf '%s\\n' "$*" >> "$FAKE_LOG.all"
rm -f "$FAKE_LOG.request" "$FAKE_LOG.mode"
if [ -n "$3" ]; then
  file="$XDG_RUNTIME_DIR/omarchy-notes/$3"
  cat -- "$file" > "$FAKE_LOG.request"
  stat -c %a -- "$file" "$XDG_RUNTIME_DIR/omarchy-notes" > "$FAKE_LOG.mode"
fi
printf '%s\\n' "$FAKE_ANSWER"
exit "\${FAKE_STATUS:-0}"
`

function sandbox(t, answer = { ok: true, id: "abc12345" }, extra = {}) {
  const dir = mkdtempSync(join(tmpdir(), "notes-cli-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const shell = join(dir, "shell")
  writeFileSync(shell, FAKE_SHELL)
  chmodSync(shell, 0o755)
  const log = join(dir, "log")
  const runtime = join(dir, "run")
  mkdirSync(runtime)
  const env = {
    ...process.env,
    HOME: dir,
    XDG_RUNTIME_DIR: runtime,
    OMARCHY_NOTES_SHELL: shell,
    OMARCHY_NOTES_BIN_DIR: join(dir, "bin"),
    FAKE_LOG: log,
    FAKE_ANSWER: typeof answer === "string" ? answer : JSON.stringify(answer),
    ...extra
  }
  return {
    dir,
    requests: join(runtime, "omarchy-notes"),
    arguments: () => readFileSync(log + ".all", "utf8"),
    modes: () => readFileSync(log + ".mode", "utf8").trim().split("\n"),
    run(args, input = "") {
      return spawnSync(CLI, args, { env, input, encoding: "utf8" })
    },
    request() {
      if (!existsSync(log)) return null
      const [target, method] = readFileSync(log, "utf8").split("\0")
      const file = log + ".request"
      return { target, method, payload: existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : null }
    }
  }
}

test("add sends the text and the options, and prints the new id", (t) => {
  const box = sandbox(t)
  const result = box.run(["add", "Buy", "milk", "--color", "blue", "--pin", "--wide"])
  assert.equal(result.status, 0, result.stderr)
  assert.equal(result.stdout, "abc12345\n")
  assert.deepEqual(box.request(), {
    target: "rafi.notes",
    method: "add",
    payload: { color: "blue", pin: true, size: "wide", body: "Buy milk" }
  })
})

test("add reads the text from a pipe and keeps its lines", (t) => {
  const box = sandbox(t)
  assert.equal(box.run(["add"], "# Title\n\n- one\n- \"two\" $HOME\n").status, 0)
  assert.equal(box.request().payload.body, '# Title\n\n- one\n- "two" $HOME')
})

test("a Markdown list item is text, not an option", (t) => {
  const box = sandbox(t)
  assert.equal(box.run(["add", "- [ ] milk"]).status, 0)
  assert.equal(box.request().payload.body, "- [ ] milk")
})

test("an unknown option or color is refused before anything is sent", (t) => {
  const box = sandbox(t)
  assert.equal(box.run(["add", "x", "--bogus"]).status, 2)
  assert.equal(box.run(["add", "x", "--color", "beige"]).status, 2)
  assert.equal(box.request(), null)
})

test("set sends only what was given", (t) => {
  const box = sandbox(t)
  assert.equal(box.run(["set", "abc", "--unpin"]).status, 0)
  assert.deepEqual(box.request().payload, { pin: false, id: "abc" })
  assert.equal(box.run(["set", "abc"]).status, 2)
})

test("append sends the lines to add", (t) => {
  const box = sandbox(t)
  assert.equal(box.run(["append", "abc", "- [ ] eggs"]).status, 0)
  assert.deepEqual(box.request().payload, { id: "abc", append: "- [ ] eggs" })
})

test("list prints one line per note", (t) => {
  const box = sandbox(t, { ok: true, notes: [
    { id: "abc12345", pinned: true, color: "yellow", excerpt: "Release day" },
    { id: "def12345", pinned: false, color: "blue", excerpt: "" }
  ] })
  const result = box.run(["list"])
  assert.equal(result.stdout, "abc12345     * yellow    Release day\ndef12345       blue      (empty)\n")
})

test("a refusal is reported with its reason", (t) => {
  const box = sandbox(t, { ok: false, error: "not-found", message: "no note has the id zzz" })
  const result = box.run(["show", "zzz"])
  assert.equal(result.status, 1)
  assert.match(result.stderr, /no note has the id zzz/)
})

test("a text too long to send is refused", (t) => {
  const box = sandbox(t)
  const result = box.run(["add", "-"], "x".repeat(140000))
  assert.equal(result.status, 1)
  assert.match(result.stderr, /too long/)
  assert.equal(box.request(), null)
})

test("edit saves what the editor left, guarded by the edit time", (t) => {
  const box = sandbox(t, { ok: true, note: { id: "abc12345", body: "old", updated: 42 } })
  const editor = join(box.dir, "editor")
  writeFileSync(editor, '#!/bin/sh\nprintf "new text" > "$1"\n')
  chmodSync(editor, 0o755)
  const result = spawnSync(CLI, ["edit", "abc"], {
    encoding: "utf8",
    env: { ...process.env, HOME: box.dir, XDG_RUNTIME_DIR: box.dir, VISUAL: editor,
      OMARCHY_NOTES_SHELL: join(box.dir, "shell"), FAKE_LOG: join(box.dir, "log"),
      FAKE_ANSWER: JSON.stringify({ ok: true, note: { id: "abc12345", body: "old", updated: 42 } }) }
  })
  assert.equal(result.status, 0, result.stderr)
  assert.deepEqual(box.request().payload, { id: "abc12345", body: "new text", ifUpdated: 42 })
})

test("search sends the words as one query and prints what matches", (t) => {
  const box = sandbox(t, { ok: true, notes: [{ id: "abc12345", pinned: true, color: "blue", excerpt: "Release sync" }] })
  const result = box.run(["search", "release", "friday"])
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /^abc12345 +\* blue +Release sync$/m)
  assert.deepEqual([box.request().method, box.request().payload], ["search", { query: "release friday" }])
  assert.deepEqual(JSON.parse(box.run(["search", "release", "--json"]).stdout)[0].id, "abc12345")
  box.run(["search", "--", "--json"])
  assert.deepEqual(box.request().payload, { query: "--json" })
})

test("search says when nothing matches, and needs words", (t) => {
  const box = sandbox(t, { ok: true, notes: [] })
  const result = box.run(["search", "nothing"])
  assert.deepEqual([result.status, result.stdout, result.stderr], [0, "", "No note matches.\n"])
  assert.equal(box.run(["search"]).status, 2)
  assert.equal(box.run(["search", "  "]).status, 2)
})

test("the commands that name a note send its id", (t) => {
  const box = sandbox(t, { ok: true, id: "abc12345", note: { body: "# Hi", updated: 1 } })
  const sent = (...args) => {
    const result = box.run(args)
    assert.equal(result.status, 0, result.stderr)
    const { method, payload } = box.request()
    return [method, payload]
  }
  assert.deepEqual(sent("show", "abc"), ["read", { id: "abc" }])
  assert.deepEqual(sent("rm", "abc"), ["remove", { id: "abc" }])
  assert.deepEqual(sent("pin", "abc"), ["update", { id: "abc", pin: true }])
  assert.deepEqual(sent("unpin", "abc"), ["update", { id: "abc", pin: false }])
  assert.deepEqual(sent("open", "abc"), ["show", { id: "abc", mode: "preview" }])
  assert.equal(box.run(["show", "abc"]).stdout, "# Hi\n")
})

test("list keeps a backslash as it is", (t) => {
  const box = sandbox(t, { ok: true, notes: [{ id: "abc12345", pinned: false, color: "gray", excerpt: "C:\\temp" }] })
  assert.match(box.run(["list"]).stdout, /C:\\temp$/m)
})

test("the text of a note is never an argument of the shell client", (t) => {
  const box = sandbox(t, { ok: true, id: "abc12345", note: { id: "abc12345", body: "old", updated: 42 } })
  assert.equal(box.run(["add", "-"], "secret from a pipe").status, 0)
  assert.equal(box.run(["append", "abc", "-"], "secret appended").status, 0)
  assert.equal(box.run(["set", "abc", "-"], "secret replaced").status, 0)
  const editor = join(box.dir, "editor")
  writeFileSync(editor, '#!/bin/sh\necho "secret from the editor" > "$1"\n')
  chmodSync(editor, 0o755)
  const edited = spawnSync(CLI, ["edit", "abc"], {
    env: { ...process.env, XDG_RUNTIME_DIR: join(box.dir, "run"), OMARCHY_NOTES_SHELL: join(box.dir, "shell"),
      FAKE_LOG: join(box.dir, "log"), VISUAL: editor,
      FAKE_ANSWER: JSON.stringify({ ok: true, note: { id: "abc12345", body: "old", updated: 42 } }) },
    encoding: "utf8"
  })
  assert.equal(edited.status, 0, edited.stderr)
  assert.equal(box.request().payload.body, "secret from the editor")
  const sent = box.arguments()
  assert.doesNotMatch(sent, /secret/)
  for (const line of sent.trim().split("\n")) assert.match(line, / request-[A-Za-z0-9]{10}$/)
})

test("a request file is private, and gone when the command ends", (t) => {
  for (const [answer, extra] of [
    [{ ok: true, id: "abc12345" }, {}],
    [{ ok: false, error: "not-found", message: "no such note" }, {}],
    ["not JSON", {}],
    [{ ok: true }, { FAKE_STATUS: "1" }]
  ]) {
    const box = sandbox(t, answer, extra)
    box.run(["append", "abc", "text"])
    assert.deepEqual(box.modes(), ["600", "700"])
    assert.deepEqual(readdirSync(box.requests), [])
  }
})

test("an unexpected answer is not repeated to the user", (t) => {
  const box = sandbox(t, "garbled, with the secret of a note")
  const result = box.run(["list"])
  assert.equal(result.status, 1)
  assert.match(result.stderr, /unexpected answer/)
  assert.doesNotMatch(result.stderr, /secret/)
})

test("a request folder that is a link is refused", (t) => {
  const box = sandbox(t)
  const elsewhere = join(box.dir, "elsewhere")
  mkdirSync(elsewhere)
  symlinkSync(elsewhere, box.requests)
  const result = box.run(["add", "x"])
  assert.equal(result.status, 1)
  assert.equal(box.request(), null)
  assert.deepEqual(readdirSync(elsewhere), [])
})
