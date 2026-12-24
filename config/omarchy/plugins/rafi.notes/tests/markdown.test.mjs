import test from "node:test"
import assert from "node:assert/strict"

import {
  MAX_TEXT_LENGTH,
  clampText,
  normalize,
  sanitize,
  excerpt,
  isWebLink,
  restyle
} from "../lib/Markdown.mjs"

// What a reader sees: the zero-width spaces that disarm code are not drawn.
const seen = (text) => sanitize(text).replace(/\u200b/g, "")

test("normalize rewrites line endings and drops control characters", () => {
  assert.equal(normalize("a\r\nb\rc\u0000d\u001ee\u001ff\tg"), "a\nb\ncdef\tg")
  assert.equal(normalize(undefined), "")
  assert.equal(normalize(null), "")
})

test("clampText cuts on a character boundary", () => {
  assert.equal(clampText("hello", 3), "hel")
  assert.equal(clampText("hello", 10), "hello")
  // "😀" is one character made of two UTF-16 units.
  assert.equal(clampText("a😀b", 2), "a")
  assert.equal(clampText("abc", MAX_TEXT_LENGTH), "abc")
})

test("sanitize escapes raw HTML so it shows as the characters typed", () => {
  assert.equal(sanitize("a <b>bold</b> c"), "a &lt;b>bold&lt;/b> c")
  assert.equal(sanitize("<div onclick=\"x()\">hi</div>"), "&lt;div onclick=\"x()\">hi&lt;/div>")
  assert.equal(sanitize("5 < 6 and 7 > 3"), "5 &lt; 6 and 7 > 3")
})

test("sanitize neutralizes image tags that would load a resource", () => {
  // The regression for markup-shaped input: none of these may reach the
  // renderer as anything but text.
  const tracker = '<img src="https://example.invalid/tracker">'
  const local = '<img src="file:///etc/passwd" width="400" height="400">'
  for (const payload of [tracker, local, "<svg onload=alert(1)>", "<script>x()</script>"]) {
    const out = sanitize(payload)
    assert.ok(!/<[a-zA-Z/!?]/.test(out), `still markup-shaped: ${out}`)
    assert.ok(!/<img/i.test(out), `still an image: ${out}`)
  }
})

test("sanitize turns an image with a web address into a plain link", () => {
  // Nothing is fetched to be shown; the label is a link instead.
  assert.equal(
    sanitize("![alt text](https://example.invalid/a.png \"title\")"),
    "\\![alt text](https://example.invalid/a.png \"title\")"
  )
  assert.equal(sanitize("![a][ref]\n\n[ref]: https://example.invalid/a.png"), "\\![a][ref]\n\n[ref]: https://example.invalid/a.png")
  assert.equal(sanitize("!![a](https://example.invalid/a.png)"), "!\\![a](https://example.invalid/a.png)")
  assert.equal(sanitize("\\![a](https://example.invalid/a.png)"), "\\![a](https://example.invalid/a.png)")
})

test("sanitize keeps a link only when it points at a web address", () => {
  // Anything else would be handed to whatever the system has registered for
  // its scheme, or read from disk, so it is shown as the characters typed.
  assert.equal(sanitize("[ok](https://example.com/a?b=1)"), "[ok](https://example.com/a?b=1)")
  assert.equal(sanitize("[ok](HTTP://example.com)"), "[ok](HTTP://example.com)")
  assert.equal(sanitize("[t](https://example.com \"the title\")"), "[t](https://example.com \"the title\")")
  assert.equal(sanitize("[w](https://en.wikipedia.org/wiki/X_(y))"), "[w](https://en.wikipedia.org/wiki/X_(y))")
  assert.equal(sanitize("[w](<https://example.com/a>)"), "[w](<https://example.com/a>)")

  assert.equal(sanitize("[bad](javascript:alert(1))"), "\\[bad\\]\\(javascript:alert\\(1\\)\\)")
  assert.equal(sanitize("[f](file:///etc/passwd)"), "\\[f\\]\\(file:///etc/passwd\\)")
  assert.equal(sanitize("[l](<javascript:alert(1)>)"), "\\[l\\]\\(&lt;javascript:alert\\(1\\)>\\)")
  // An address with a space in it is not an address.
  assert.equal(sanitize("[e](<https://example.com/a b>)"), "\\[e\\]\\(&lt;https://example.com/a b>\\)")
  assert.equal(sanitize("[n [b] c](javascript:alert(1))"), "\\[n \\[b\\] c\\]\\(javascript:alert\\(1\\)\\)")
  assert.equal(sanitize("[e](&#106;avascript:alert(1))"), "\\[e\\]\\(&#106;avascript:alert\\(1\\)\\)")
  assert.equal(sanitize("see ![a](x.png \"title\") here"), "see \\!\\[a\\]\\(x.png \"title\"\\) here")
  assert.equal(sanitize("![img](file:///x.png)"), "\\!\\[img\\]\\(file:///x.png\\)")
  assert.equal(sanitize("![a](b)"), "\\!\\[a\\]\\(b\\)")
  assert.equal(sanitize("!![a](x)"), "!\\!\\[a\\]\\(x\\)")
  assert.equal(sanitize("\\![a](x)"), "\\!\\[a\\]\\(x\\)")
  // A destination on the next line is not looked at, so the link is closed.
  assert.equal(sanitize("[a](\njavascript:alert(1)\n)"), "[a]" + "\\(" + "\njavascript:alert(1)\n)")
})

test("sanitize neutralizes a link reference definition that is not a web address", () => {
  assert.equal(sanitize("[r]: file:///etc/passwd\n\n[read][r]"), "\\[r\\]: file:///etc/passwd\n\n[read][r]")
  assert.equal(sanitize("[r]: javascript:alert(1)"), "\\[r\\]: javascript:alert(1)")
  assert.equal(sanitize("[r]: <javascript:alert(1)>"), "\\[r\\]: &lt;javascript:alert(1)>")
  // With nothing after the colon the destination is on the next line.
  assert.equal(sanitize("[r]:\nfile:///etc/passwd"), "\\[r\\]:\nfile:///etc/passwd")
  // A web address stays a definition: the line renders as nothing, and the
  // reference works as a link.
  assert.equal(sanitize("[r]: https://example.com/a\n\n[read][r]"), "[r]: https://example.com/a\n\n[read][r]")
  // In a fenced block it is code.
  assert.equal(sanitize("```\n[r]: file:///x\n```"), "```\n[r]: file:///x\n```")
  // A bracket at the start of a line that is not a definition is only text.
  assert.equal(sanitize("[buy milk] and [x] (y)"), "[buy milk] and [x] (y)")
})

test("sanitize keeps an angle-bracket web address working as a link", () => {
  assert.equal(sanitize("<https://example.com/a?b=1>"), "[https://example.com/a?b=1](https://example.com/a?b=1)")
  // Not a web address: it is only text.
  assert.equal(sanitize("<javascript:alert(1)>"), "&lt;javascript:alert(1)>")
})

test("sanitize leaves fenced code as written", () => {
  const source = [
    "before",
    "```html",
    "<div class=\"x\">![a](b.png)</div>",
    "```",
    "after <b>"
  ].join("\n")
  assert.equal(seen(source), [
    "before",
    "```html",
    "<div class=\"x\">![a](b.png)</div>",
    "```",
    "after &lt;b>"
  ].join("\n"))
})

test("sanitize tells a closing fence by its mark and length", () => {
  assert.equal(seen("~~~\n```\n<img>\n~~~\n<b>"), "~~~\n```\n<img>\n~~~\n&lt;b>")
  assert.equal(seen("````\n```\n<img>\n````\n<b>"), "````\n```\n<img>\n````\n&lt;b>")
})

test("sanitize keeps an unclosed fence as code to the end", () => {
  assert.equal(seen("```\n<img>\nmore"), "```\n<img>\nmore")
})

test("sanitize leaves code spans as written and escapes around them", () => {
  assert.equal(seen("a `<b>` c <i>"), "a `<b>` c &lt;i>")
  assert.equal(seen("``a ` b`` <u>"), "``a ` b`` &lt;u>")
  // An opening run with no closing run of the same length is not a span.
  assert.equal(seen("` <b>"), "` &lt;b>")
  assert.equal(seen("`no close <b>"), "`no close &lt;b>")
})

test("sanitize strips the separators an IPC request is split on", () => {
  assert.equal(sanitize("a\u001fb\u001ec"), "abc")
})

test("sanitize is idempotent", () => {
  const samples = [
    "![a](b) <i>x</i> `<b>` ![c](d)",
    "<https://example.com> and !![x](y)",
    "```\n<img>\n```\n\\![z](w)",
    "[a](file:///x) ![b](c.png) [n [b] c](javascript:alert(1))",
    "[r]: file:///y [t](https://e.com \"title\") [w](<https://e.com/a b>)",
    "[a](\nfile:///x\n)",
    "[a]([a]([a](",
    "[x](<javascript:alert(1)>) \\<b> \\\\![i](c)",
    "![i](<https://e.com/a b>) [![i](https://x/i.png)](https://e.com)"
  ]
  for (const sample of samples) assert.equal(sanitize(sanitize(sample)), sanitize(sample), sample)
})

test("sanitize stays quick on a line made to be slow", () => {
  // Every "[" of a line would once have started a search of the rest of it.
  const lines = {
    brackets: "[".repeat(50000),
    linkish: "[a](".repeat(20000),
    nested: "[".repeat(25000) + "x" + "]".repeat(25000) + "(https://example.com)",
    backticks: "`` `".repeat(20000)
  }
  for (const name of Object.keys(lines)) {
    const started = process.hrtime.bigint()
    const once = sanitize(lines[name])
    const ms = Number(process.hrtime.bigint() - started) / 1e6
    assert.ok(ms < 2000, `${name} took ${ms.toFixed(0)}ms`)
    assert.equal(sanitize(once), once, `${name} is not idempotent`)
  }
})

test("excerpt gives the first line of text without markup", () => {
  assert.equal(excerpt("# Title here\n\nbody"), "Title here")
  assert.equal(excerpt("- [ ] **Buy** milk\n- x"), "Buy milk")
  assert.equal(excerpt("> quoted `code` text"), "quoted code text")
  assert.equal(excerpt("[label](https://x)"), "label")
  assert.equal(excerpt(""), "")
  assert.equal(excerpt("\n\n   \n"), "")
  assert.equal(excerpt("abcdef", 4), "abc…")
})

test("isWebLink accepts only web addresses", () => {
  assert.equal(isWebLink("https://example.com/a"), true)
  assert.equal(isWebLink("http://x"), true)
  assert.equal(isWebLink("HTTPS://X"), true)
  assert.equal(isWebLink("file:///etc/passwd"), false)
  assert.equal(isWebLink("javascript:alert(1)"), false)
  assert.equal(isWebLink("https://a b"), false)
  assert.equal(isWebLink(undefined), false)
})

test("sanitize leaves nothing in code that could load or tag", () => {
  const out = sanitize("```\n![a](file:///x) <img>\n```\n`![b](c) <i>`")
  assert.doesNotMatch(out, /!\[|<[a-z]/i)
})

test("a backtick fence with a backtick after it is text, and is escaped", () => {
  assert.doesNotMatch(sanitize("```a`b\n![x](file:///etc/hosts)"), /(^|[^\\])!\[/)
})

test("a label nested past the limit keeps no raw tag", () => {
  const link = "](https://a.b)"
  assert.doesNotMatch(sanitize("[".repeat(10) + "<img>" + link.repeat(10)), /<img/)
})

test("restyle colors links and leaves the rest to the element showing it", () => {
  const html = '<body style=" font-family:\'Sans\';"><p style="color:#111111;">x ' +
    '<a href="https://a.b"><span style=" text-decoration: underline; color:#798186;">a</span>' +
    '<span style=" color:#798186;">b</span></a></p></body>'
  const out = restyle(html, "#ff0000", "#1a000000")
  assert.match(out, /^<body><p style="color:#111111;">/)
  assert.equal(out.match(/color:#ff0000/g).length, 2)
})

test("restyle shades code and makes a whole table head bold", () => {
  const html = '<p>Run <span style=" font-family:\'monospace\';">ls</span></p>' +
    '<table border="1"><tr><td>\n<p style="a">env</p></td></tr><tr><td>\n<p style="b">prod</p></td></tr></table>'
  const out = restyle(html, "#ff0000", "#1a000000")
  assert.match(out, /font-family:'monospace'; background-color:#1a000000;">ls</)
  assert.match(out, /<p style="a"><b>env<\/b><\/p>/)
  assert.match(out, /<p style="b">prod<\/p>/)
})
