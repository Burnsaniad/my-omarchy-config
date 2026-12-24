import QtQuick
import Quickshell
import Quickshell.Io
import "Bus.js" as Bus
import "Model.js" as Model

// The only part that touches the system. The shell makes one of these however
// many bars there are, so each sleep is captured and written once. Between
// sleeps nothing runs: the socket below waits for logind without a process.
Item {
  id: root

  // Replaced by the tests.
  property string busPath: "/run/dbus/system_bus_socket"
  property string directory: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy-sleep-doctor"
  property var snapshotCommand: ["bash", decodeURIComponent(Qt.resolvedUrl("snapshot.sh").toString().replace(/^file:\/\//, ""))]
  property string journalProgram: "journalctl"

  property var records: []
  readonly property var view: Model.buildView(records)
  property int damaged: 0
  // "" | "unreadable" (left alone, nothing is saved) | "unwritable"
  property string storageProblem: ""
  // The first look at the journal is done, so an empty history is really empty.
  property bool ready: false
  property var note: ({ before: null, checked: 0, seen: 0 })
  readonly property bool attention: view.groups.length > 0 && view.groups[0].attention && view.groups[0].end > note.seen

  function markSeen() {
    if (view.groups.length > 0 && view.groups[0].end > note.seen) saveNote({ seen: view.groups[0].end })
  }

  function saveNote(changes) {
    note = Object.assign({}, note, changes)
    if (storageProblem !== "unreadable") noteFile.setText(JSON.stringify(note) + "\n")
  }

  // ---- Sleep signal -------------------------------------------------------

  property string heard: ""

  Socket {
    id: bus
    path: root.busPath
    onConnectionStateChanged: {
      if (connected) {
        root.heard = ""
        write(Bus.greeting())
        flush()
      } else {
        busRetry.restart()
      }
    }
    onError: busRetry.restart()
    parser: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        var read = Bus.readSignals(root.heard + data)
        root.heard = read.rest
        read.signals.forEach(root.sleepChanged)
      }
    }
  }

  // Only ever runs after the bus has gone away.
  Timer {
    id: busRetry
    interval: 60000
    onTriggered: {
      bus.connected = true
      root.look(latestProc)
    }
  }

  function sleepChanged(goingDown) {
    if (goingDown) {
      beforeProc.askedAt = Date.now()
      beforeProc.running = true
    } else {
      look(afterProc)
    }
  }

  function look(process) {
    if (!process.running) process.running = true
  }

  // Omarchy holds logind back until the screen is locked, which leaves this
  // far more time than it takes; it doesn't hold anything back itself.
  Process {
    id: beforeProc
    property real askedAt: 0
    command: root.snapshotCommand
    stdout: StdioCollector {
      onStreamFinished: {
        // Frozen half way, it finished after the sleep and describes that.
        if (Date.now() - beforeProc.askedAt > 5000) return
        root.saveNote({ before: Model.parseSnapshot(text, Date.now()) })
      }
    }
  }

  Process {
    id: afterProc
    command: root.snapshotCommand
    stdout: StdioCollector {
      onStreamFinished: {
        var snapshot = Model.parseSnapshot(text, Date.now())
        root.readJournal({ before: root.note.before, after: snapshot, latest: snapshot })
        root.saveNote({ before: null })
      }
    }
  }

  // At startup, for sleeps that nobody was there to capture.
  Process {
    id: latestProc
    command: root.snapshotCommand
    stdout: StdioCollector {
      onStreamFinished: {
        var before = root.note.before
        root.readJournal({ before: before, after: null, latest: Model.parseSnapshot(text, Date.now()) })
        if (before) root.saveNote({ before: null })
      }
    }
  }

  // ---- Journal ------------------------------------------------------------

  property var journalJobs: []

  function readJournal(job) {
    journalJobs.push(job)
    nextJournal()
  }

  function nextJournal() {
    if (journalJobs.length === 0 || journalProc.running) return
    // A minute's overlap costs nothing: known sleeps are skipped. A time in
    // the future was noted before the clock was set back.
    var since = note.checked > 0 && note.checked < Date.now() ? note.checked - 60000 : Date.now() - 30 * 24 * 3600 * 1000
    journalProc.command = [journalProgram, "-q", "--no-pager", "-o", "json", "--reverse", "-n", "5000",
      "--output-fields=MESSAGE,_TRANSPORT,_BOOT_ID,_SOURCE_MONOTONIC_TIMESTAMP",
      "--since=@" + Math.floor(since / 1000),
      "--grep=^PM: (suspend|hibernation: hibernation) (entry|exit)|^PM: .*(failed|rolling back)|failed to suspend|^Freezing .*(failed|aborted)|didn't reach deepest state|did not enter .*!!!|^Lid opened|^Power key pressed",
      "_TRANSPORT=kernel", "+", "_SYSTEMD_UNIT=systemd-logind.service"]
    journalProc.running = true
  }

  Process {
    id: journalProc
    stdout: StdioCollector { id: journalOutput }
    onExited: {
      var job = root.journalJobs[0]
      var cycles = Model.parseJournal(journalOutput.text, job.latest.boot)
      if (job.before && job.after && !job.again && !cycles.some(function(c) { return !c.lost && c.end > job.before.at })) {
        job.again = true
        journalRetry.start()
        return
      }
      root.journalJobs.shift()
      var found = Model.newRecords(root.records, cycles, job.before, job.after, job.latest)
      if (found.length > 0) {
        root.records = Model.prune(root.records.concat(found), Date.now())
        if (root.storageProblem !== "unreadable") historyFile.setText(Model.writeHistory(root.records))
      }
      root.saveNote({ checked: Date.now() })
      root.ready = true
      // The process still counts as running while it reports its exit.
      Qt.callLater(root.nextJournal)
    }
  }

  // Just after a wake the log can trail behind. Asked once more, not again.
  Timer {
    id: journalRetry
    interval: 1000
    onTriggered: root.nextJournal()
  }

  // ---- Storage ------------------------------------------------------------

  // Files are replaced in place and keep their owner-only mode. Startup
  // readers live inside a Loader so their StdioCollector buffers are released
  // once loading completes.
  property bool startupActive: true

  Loader {
    active: root.startupActive
    sourceComponent: Item {
      Process {
        running: true
        command: ["sh", "-c", "umask 077; mkdir -p -- \"$1\" && chmod 700 -- \"$1\" && touch -- \"$1/history.jsonl\" \"$1/note.json\"", "sh", root.directory]
        onExited: {
          historyFile.path = root.directory + "/history.jsonl"
          noteFile.path = root.directory + "/note.json"
          readNote.running = true
        }
      }

      // Read bounded state off the main thread so oversized, non-regular, or
      // damaged files cannot stall the shell or exhaust memory.
      Process {
        id: readNote
        command: ["sh", "-c", "f=\"$1/note.json\"; [ -f \"$f\" ] && [ -r \"$f\" ] || exit 3; size=$(stat -Lc %s -- \"$f\") || exit 3; [ \"$size\" -le \"$2\" ] || exit 4; head -c \"$2\" -- \"$f\" || exit 3", "sh", root.directory, String(Model.MAX_NOTE_BYTES)]
        stdout: StdioCollector { id: noteOutput }
        onExited: function(exitCode) {
          if (exitCode === 0) root.note = Model.parseState(noteOutput.text)
          else {
            if (exitCode === 4) console.warn("sleep-doctor: note.json exceeded size limit; ignoring it")
            root.note = Model.parseState("")
          }
          readHistory.running = true
        }
      }

      Process {
        id: readHistory
        command: ["bash", "-c", "set -o pipefail; f=\"$1/history.jsonl\"; [ -f \"$f\" ] && [ -r \"$f\" ] || exit 3; size=$(stat -Lc %s -- \"$f\") || exit 3; tail -c \"$2\" -- \"$f\" | tail -n \"$3\" || exit 3; [ \"$size\" -le \"$2\" ] || exit 4", "bash", root.directory, String(Model.MAX_HISTORY_BYTES), String(Model.MAX_HISTORY_LINES)]
        stdout: StdioCollector { id: historyOutput }
        onExited: function(exitCode) {
          if (exitCode === 3) {
            root.storageProblem = "unreadable"
            root.damaged = 0
            root.records = []
            root.startWatching()
            return
          }
          var raw = historyOutput.text
          if (exitCode === 4) {
            var nl = raw.indexOf("\n")
            if (nl !== -1 && nl < raw.length - 1) raw = raw.slice(nl + 1)
            console.warn("sleep-doctor: history.jsonl exceeded size limit; reading the recent tail only")
          }
          var now = Date.now()
          var history = Model.parseHistory(raw, now)
          root.damaged = history.damaged
          root.records = Model.prune(history.records, now)
          if (root.damaged > 0) {
            console.warn("sleep-doctor: " + root.damaged + " unreadable lines in history.jsonl; the original is kept in history.damaged.jsonl")
            saveDamaged.running = true
          } else {
            root.startWatching()
          }
        }
      }

      // Hard-link instead of writing a second copy; atomicWrites on historyFile
      // leaves the original damaged inode intact at history.damaged.jsonl.
      Process {
        id: saveDamaged
        command: ["sh", "-c", "umask 077; src=\"$1/history.jsonl\"; dst=\"$1/history.damaged.jsonl\"; s=$(stat -c %d:%i -- \"$src\") || exit 1; [ \"$s\" = \"$(stat -c %d:%i -- \"$dst\" 2>/dev/null)\" ] || ln -fPT -- \"$src\" \"$dst\"", "sh", root.directory]
        onExited: function(exitCode) {
          if (exitCode !== 0) console.warn("sleep-doctor: could not link history.jsonl to history.damaged.jsonl")
          root.startWatching()
        }
      }
    }
  }

  function startWatching() {
    Qt.callLater(function() { root.startupActive = false })
    bus.connected = true
    look(latestProc)
  }

  FileView {
    id: historyFile
    preload: false
    atomicWrites: true
    printErrors: false
    onSaveFailed: root.storageProblem = "unwritable"
    onSaved: if (root.storageProblem === "unwritable") root.storageProblem = ""
  }

  FileView {
    id: noteFile
    preload: false
    atomicWrites: true
    printErrors: false
    // Must be on disk before the machine goes down.
    blockWrites: true
  }
}
