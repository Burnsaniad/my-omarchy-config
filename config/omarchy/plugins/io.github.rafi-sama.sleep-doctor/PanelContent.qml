pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons as Commons
import qs.Ui

// The panel's face. One sleep is selected, the last one to begin with: the
// top half explains it, the chart and the list below choose another, and
// Enter swaps the list for the evidence behind the explanation.
PanelKeyCatcher {
  id: root

  property var view: null
  property bool running: true
  property string storageProblem: ""
  property int damaged: 0
  property color foreground: Commons.Color.foreground
  property string fontFamily: Commons.Style.font.family

  readonly property var groups: view ? view.groups : []
  property int selected: 0
  property bool evidenceShown: false
  readonly property var sleep: groups.length > 0 ? groups[Math.min(selected, groups.length - 1)] : null

  // Not so for a suspend that failed or a machine that never came back.
  readonly property bool slept: !!sleep && sleep.verdict !== "failed" && sleep.verdict !== "lost"

  readonly property color dim: Commons.Util.alpha(foreground, 0.7)
  readonly property color faint: Commons.Util.alpha(foreground, 0.12)
  readonly property var glyphs: ({ good: "󰒲", drained: "󰂃", noDeep: "󰒳", waking: "󰀠", failed: "󰗖", lost: "󰚦", unknown: "󰘥" })
  readonly property int rows: 5
  readonly property int columns: 14

  readonly property alias scrolled: flick.contentY
  readonly property alias atEnd: flick.atYEnd

  function reset() {
    selected = 0
    evidenceShown = false
    flick.contentY = 0
  }

  // Newer is up in the list and right in the chart.
  function move(older) {
    selected = Math.max(0, Math.min(groups.length - 1, selected + older))
    if (flick.interactive) scroll(selected === 0 ? -1 : 1, flick.contentHeight)
  }

  function scroll(direction, distance) {
    flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + direction * distance))
  }

  implicitHeight: column.implicitHeight
  onMoveRequested: function(dx, dy) {
    if (dy !== 0 && evidenceShown && flick.interactive) scroll(dy, Commons.Style.space(60))
    else move(dy !== 0 ? dy : -dx)
  }
  onActivateRequested: if (sleep) evidenceShown = !evidenceShown
  onEvidenceShownChanged: flick.contentY = 0

  Words { id: words }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Commons.Style.font.body
    elide: Text.ElideRight
  }

  // A name on the left and its value on the right; a long value wraps.
  component Fact: Item {
    id: fact
    property string label: ""
    property string value: ""
    property bool strong: false
    width: parent ? parent.width : 0
    implicitHeight: Math.max(factLabel.implicitHeight, factValue.implicitHeight)

    Label {
      id: factLabel
      anchors.left: parent.left
      text: fact.label
      color: root.dim
    }
    Label {
      id: factValue
      anchors.left: factLabel.right
      anchors.leftMargin: Commons.Style.space(16)
      anchors.right: parent.right
      horizontalAlignment: Text.AlignRight
      wrapMode: Text.Wrap
      maximumLineCount: 6
      font.bold: fact.strong
      text: fact.value
    }
  }

  component Note: BorderSurface {
    id: note
    property string icon: ""
    property string text: ""
    width: parent ? parent.width : 0
    implicitHeight: noteText.implicitHeight + Commons.Style.space(16)
    color: Commons.Style.normalFillFor(root.foreground, Commons.Color.accent)
    borderSpec: Commons.Border.none()
    radius: Commons.Style.cornerRadius

    Label {
      id: noteIcon
      anchors.left: parent.left
      anchors.leftMargin: Commons.Style.space(10)
      anchors.top: noteText.top
      text: note.icon
    }
    Label {
      id: noteText
      anchors.left: noteIcon.right
      anchors.leftMargin: Commons.Style.space(8)
      anchors.right: parent.right
      anchors.rightMargin: Commons.Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      wrapMode: Text.Wrap
      elide: Text.ElideNone
      text: note.text
    }
  }

  Flickable {
    id: flick
    anchors.fill: parent
    contentHeight: column.implicitHeight
    // Only a small screen or a large font needs to scroll.
    interactive: contentHeight > height + 1
    clip: interactive
    boundsBehavior: Flickable.StopAtBounds

    Column {
      id: column
      width: flick.width
      spacing: Commons.Style.spacing.panelGap

      // ---- Nothing to show yet ----
      Column {
        visible: !root.sleep
        width: parent.width
        topPadding: Commons.Style.space(18)
        bottomPadding: Commons.Style.space(18)
        spacing: Commons.Style.space(8)

        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.running ? "󰒲" : "󰗖"
          font.pixelSize: Commons.Style.font.displayLarge
          color: root.dim
        }
        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: words.t(root.running ? "empty.title" : "stopped.title")
          font.pixelSize: Commons.Style.font.title
          font.bold: true
        }
        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.Wrap
          color: root.dim
          text: words.t(root.running ? "empty.body" : "stopped.body")
        }
      }

      // ---- The verdict ----
      Item {
        id: hero
        visible: !!root.sleep
        width: parent.width
        implicitHeight: Math.max(heroIcon.implicitHeight, heroWords.implicitHeight, heroNumber.implicitHeight)
        readonly property bool hasBattery: !!root.sleep && root.sleep.battery.lost !== null

        Label {
          id: heroIcon
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: root.sleep ? root.glyphs[root.sleep.verdict] : ""
          color: root.sleep && root.sleep.attention ? Commons.Color.warning : root.foreground
          font.pixelSize: Commons.Style.font.display
          elide: Text.ElideNone
        }
        Column {
          id: heroWords
          anchors.left: heroIcon.right
          anchors.leftMargin: Commons.Style.heroTitleInset(heroIcon.width)
          anchors.right: heroNumber.left
          anchors.rightMargin: Commons.Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Commons.Style.space(2)

          Label {
            width: parent.width
            text: root.sleep ? words.t("verdict." + root.sleep.verdict) : ""
            font.pixelSize: Commons.Style.font.title
            font.bold: true
          }
          Label {
            width: parent.width
            text: root.sleep ? words.span(root.sleep) : ""
            color: root.dim
            font.pixelSize: Commons.Style.font.bodySmall
          }
        }
        Column {
          id: heroNumber
          visible: root.slept
          width: visible ? implicitWidth : 0
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter

          Label {
            anchors.right: parent.right
            text: !root.sleep ? "" : hero.hasBattery ? words.change(root.sleep.battery) : words.duration(root.sleep.seconds)
            font.pixelSize: Commons.Style.font.displayLarge
            font.bold: true
          }
          Label {
            anchors.right: parent.right
            text: {
              if (!root.sleep || !hero.hasBattery) return words.t("panel.asleep")
              var battery = root.sleep.battery
              if (battery.perHour !== null) return words.t("battery.perHour").arg(words.rate(battery.perHour))
              return words.t(battery.lost < 0 ? "battery.gained" : "battery.total")
            }
            color: root.dim
            font.pixelSize: Commons.Style.font.bodySmall
          }
        }
      }

      // ---- The facts ----
      Column {
        visible: !!root.sleep
        width: parent.width
        spacing: Commons.Style.spacing.labelGap

        Fact {
          visible: root.slept && hero.hasBattery
          label: words.t("panel.asleep")
          value: root.sleep ? words.duration(root.sleep.seconds) : ""
        }
        Fact {
          visible: !!root.sleep && root.sleep.battery.from !== null
          label: words.t("panel.battery")
          value: {
            if (!visible) return ""
            var battery = root.sleep.battery
            var from = words.number(Math.round(battery.from)) + "%"
            return battery.to === null ? from : words.t("panel.change").arg(from).arg(words.number(Math.round(battery.to)) + "%")
          }
        }
        Fact {
          visible: !!root.sleep && root.sleep.wakes > 0
          label: words.t("panel.wokeAlone")
          value: visible ? words.times("panel.wakes", root.sleep.wakes) : ""
        }
        Fact {
          visible: !!root.sleep && root.sleep.fails > 0
          label: words.t("panel.failed")
          value: visible ? words.times("panel.fails", root.sleep.fails) : ""
        }
        Fact {
          visible: root.slept
          label: words.t("panel.deep")
          strong: !!root.sleep && root.sleep.deep !== null
          value: {
            if (!root.sleep) return ""
            if (root.sleep.deep !== null) return words.deep(root.sleep.deep)
            switch (root.sleep.deepWhy) {
            case "hibernated": return words.t("panel.deepHibernated")
            case "s3": return words.t("panel.deepS3")
            case "unsupported": return words.t("panel.deepUnsupported")
            }
            return words.t("panel.deepMissed")
          }
        }
        Item {
          visible: root.slept && root.sleep.deep !== null
          width: parent.width
          implicitHeight: Commons.Style.space(13)

          Rectangle {
            y: Commons.Style.space(1)
            width: parent.width
            height: Commons.Style.space(6)
            radius: height / 2
            color: root.faint

            Rectangle {
              anchors.left: parent.left
              height: parent.height
              radius: parent.radius
              width: root.sleep && root.sleep.deep > 0 ? Math.max(height, parent.width * root.sleep.deep) : 0
              color: root.foreground
            }
          }
        }
        Item {
          visible: root.slept
          width: parent.width
          implicitHeight: Math.max(wokenLabel.implicitHeight, wokenValue.implicitHeight)

          Label {
            id: wokenLabel
            anchors.left: parent.left
            text: words.t("panel.wokenBy")
            color: root.dim
          }
          Label {
            id: wokenValue
            anchors.left: wokenLabel.right
            anchors.leftMargin: Commons.Style.space(16)
            anchors.right: wokenSure.left
            anchors.rightMargin: wokenSure.visible ? Commons.Style.space(8) : 0
            horizontalAlignment: Text.AlignRight
            wrapMode: Text.Wrap
            maximumLineCount: 3
            text: root.sleep ? words.cause(root.sleep.cause) : ""
          }
          BorderSurface {
            id: wokenSure
            // "Unknown" already says so itself.
            visible: !!root.sleep && root.sleep.confidence !== "unknown"
            width: visible ? implicitWidth : 0
            implicitWidth: sureText.implicitWidth + Commons.Style.space(10)
            implicitHeight: sureText.implicitHeight + Commons.Style.space(2)
            anchors.right: parent.right
            anchors.verticalCenter: wokenLabel.verticalCenter
            color: "transparent"
            borderSpec: Commons.Border.controlSpec("normal", root.foreground, Commons.Color.accent)
            radius: Commons.Style.cornerRadius

            Label {
              id: sureText
              anchors.centerIn: parent
              text: root.sleep ? words.t("confidence." + root.sleep.confidence) : ""
              font.pixelSize: Commons.Style.font.caption
              color: root.dim
            }
          }
        }
      }

      // ---- What to make of it ----
      Note {
        visible: text !== ""
        icon: root.sleep && root.sleep.step ? "󰛩" : "󰘥"
        text: {
          var s = root.sleep
          if (!s) return ""
          if (s.step) {
            var step = words.t("step." + s.step.id)
            return s.step.name === "" ? step : step.arg(s.step.name)
          }
          if (s.reason !== "") return words.t("reason." + s.reason)
          return s.incomplete && s.battery.state === "missed" && !s.lost ? words.t("reason.missed") : ""
        }
      }
      Note {
        visible: text !== ""
        icon: "󰗖"
        text: root.storageProblem !== "" ? words.t("storage." + root.storageProblem)
          : root.damaged > 0 ? words.times("storage.damaged", root.damaged) : ""
      }

      PanelSeparator {
        visible: !!root.sleep
        foreground: root.foreground
      }

      // ---- History chart: drain as bars, deep sleep as the strip below ----
      Column {
        // A desktop without any readings has nothing to draw.
        visible: root.groups.some(function(g) { return g.battery.perHour !== null || g.deep !== null })
        width: parent.width
        spacing: Commons.Style.space(10)

        Item {
          width: parent.width
          implicitHeight: chartTitle.implicitHeight

          PanelSectionHeader {
            id: chartTitle
            anchors.left: parent.left
            anchors.right: usualLabel.left
            anchors.rightMargin: Commons.Style.space(8)
            elide: Text.ElideRight
            text: words.t("history.title")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
          Label {
            id: usualLabel
            readonly property var usual: root.view && root.view.usual.length > 0 ? root.view.usual[0] : null
            visible: !!usual
            anchors.right: parent.right
            anchors.baseline: chartTitle.baseline
            text: usual ? words.t("history.usual").arg(words.rate(usual.perHour)) : ""
            font.pixelSize: Commons.Style.font.caption
            color: root.dim
          }
        }

        Item {
          id: chart
          width: parent.width
          implicitHeight: barHeight + gap + stripHeight

          readonly property int barHeight: Commons.Style.space(40)
          readonly property int gap: Commons.Style.space(3)
          readonly property int stripHeight: Commons.Style.space(4)
          readonly property real slot: width / root.columns
          // The window of sleeps on show moves only when the selection leaves it.
          readonly property int oldest: Math.max(root.columns, root.selected + 1) - 1
          readonly property real peak: {
            var most = 2
            for (var i = 0; i < root.columns; i++) {
              var g = root.groups[oldest - i]
              if (g && g.battery.perHour !== null) most = Math.max(most, g.battery.perHour)
            }
            return most
          }
          readonly property int hovered: chartMouse.containsMouse ? oldest - Math.floor((LayoutMirroring.enabled ? width - chartMouse.mouseX : chartMouse.mouseX) / slot) : -1

          Row {
            Repeater {
              model: root.columns

              Item {
                id: bar
                required property int index
                readonly property var entry: root.groups[chart.oldest - index] || null
                readonly property bool current: !!entry && chart.oldest - index === root.selected
                width: chart.slot
                height: chart.implicitHeight

                CursorSurface {
                  anchors.fill: parent
                  anchors.margins: -Commons.Style.space(2)
                  anchors.leftMargin: 0
                  anchors.rightMargin: 0
                  visible: bar.current || chart.hovered === chart.oldest - bar.index && !!bar.entry
                  hasCursor: true
                  foreground: root.foreground
                }
                // A flat line where there was no rate to measure.
                Rectangle {
                  id: drain
                  readonly property var rate: bar.entry ? bar.entry.battery.perHour : null
                  visible: !!bar.entry
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Math.round(parent.width * 0.5)
                  height: rate === null ? Commons.Style.spacing.hairline
                    : Math.max(Commons.Style.space(2), Math.round(chart.barHeight * rate / chart.peak))
                  y: chart.barHeight - height
                  radius: Math.min(Commons.Style.space(2), Commons.Style.cornerRadius)
                  color: bar.entry && bar.entry.attention ? Commons.Color.warning : root.foreground
                  opacity: rate === null ? 0.4 : 1
                }
                // Trouble gets a mark of its own besides the colour: above the
                // bar, or cut out of it where there is no room above.
                Rectangle {
                  readonly property bool above: drain.y >= height * 2
                  visible: !!bar.entry && bar.entry.attention
                  anchors.horizontalCenter: parent.horizontalCenter
                  y: above ? drain.y - height * 2 : drain.y + height
                  width: Commons.Style.space(4)
                  height: width
                  radius: width / 2
                  color: above ? Commons.Color.warning : Commons.Color.popups.background
                }
                Rectangle {
                  visible: !!bar.entry
                  anchors.horizontalCenter: parent.horizontalCenter
                  y: chart.barHeight + chart.gap
                  width: Math.round(parent.width * 0.5)
                  height: chart.stripHeight
                  color: root.faint

                  Rectangle {
                    anchors.left: parent.left
                    width: parent.width * (bar.entry && bar.entry.deep !== null ? bar.entry.deep : 0)
                    height: parent.height
                    color: root.foreground
                    opacity: 0.6
                  }
                }
              }
            }
          }

          MouseArea {
            id: chartMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.groups[chart.hovered] ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (root.groups[chart.hovered]) root.selected = chart.hovered
          }
          PanelToolTip {
            readonly property var entry: root.groups[chart.hovered] || null
            visible: !!entry
            delay: 0
            fontFamily: root.fontFamily
            x: Math.max(0, Math.min(chart.width - width, chartMouse.mouseX - width / 2))
            y: -height - Commons.Style.space(6)
            text: entry ? words.safeTooltip(words.t("history.hover").arg(words.span(entry)).arg(words.t("verdict." + entry.verdict))) : ""
          }
        }
      }

      // ---- Recent sleeps ----
      Column {
        id: list
        visible: !!root.sleep && !root.evidenceShown
        width: parent.width

        readonly property int first: Math.max(0, Math.min(root.selected - root.rows + 1, root.groups.length - root.rows))
        readonly property real em: Commons.Style.font.body * 0.6
        readonly property real asleepWidth: em * 9
        readonly property real batteryWidth: em * 8
        readonly property real deepWidth: em * 6

        Item {
          width: parent.width
          implicitHeight: whenHead.implicitHeight + Commons.Style.space(4)

          Row {
            anchors.right: parent.right
            anchors.rightMargin: Commons.Style.space(8)

            Repeater {
              model: [["history.asleep", list.asleepWidth], ["history.battery", list.batteryWidth], ["history.deep", list.deepWidth]]
              Label {
                required property var modelData
                width: modelData[1]
                horizontalAlignment: Text.AlignRight
                text: words.t(modelData[0])
                color: root.dim
                font.pixelSize: Commons.Style.font.caption
              }
            }
          }
          Label {
            id: whenHead
            anchors.left: parent.left
            anchors.leftMargin: Commons.Style.space(8)
            text: words.t("history.when")
            color: root.dim
            font.pixelSize: Commons.Style.font.caption
          }
        }

        Repeater {
          model: Math.min(root.rows, root.groups.length)

          CursorSurface {
            id: row
            required property int index
            readonly property int place: list.first + index
            readonly property var entry: root.groups[place] || null
            width: list.width
            implicitHeight: rowWhen.implicitHeight + Commons.Style.space(10)
            hasCursor: place === root.selected
            foreground: root.foreground

            Label {
              id: rowIcon
              anchors.left: parent.left
              anchors.leftMargin: Commons.Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              width: Commons.Style.space(20)
              elide: Text.ElideNone
              text: row.entry ? root.glyphs[row.entry.verdict] : ""
              color: row.entry && row.entry.attention ? Commons.Color.warning : root.dim
            }
            Label {
              id: rowWhen
              anchors.left: rowIcon.right
              anchors.right: rowNumbers.left
              anchors.verticalCenter: parent.verticalCenter
              text: row.entry ? words.day(row.entry.start) + "  " + words.clock(row.entry.start) : ""
            }
            Row {
              id: rowNumbers
              anchors.right: parent.right
              anchors.rightMargin: Commons.Style.space(8)
              anchors.verticalCenter: parent.verticalCenter

              Label {
                width: list.asleepWidth
                horizontalAlignment: Text.AlignRight
                text: row.entry && !row.entry.lost ? words.duration(row.entry.seconds) : "—"
              }
              Label {
                width: list.batteryWidth
                horizontalAlignment: Text.AlignRight
                text: row.entry ? words.change(row.entry.battery) : ""
              }
              Label {
                width: list.deepWidth
                horizontalAlignment: Text.AlignRight
                text: row.entry && row.entry.deep !== null ? words.deep(row.entry.deep) : "—"
              }
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selected = row.place
            }
          }
        }

        Label {
          visible: !!root.view && !!root.view.offender
          width: parent.width
          topPadding: Commons.Style.space(8)
          leftPadding: Commons.Style.space(8)
          text: visible ? words.t("history.offender").arg(words.cause(root.view.offender)) : ""
          color: root.dim
          font.pixelSize: Commons.Style.font.bodySmall
        }
      }

      // ---- Evidence ----
      Column {
        id: evidence
        visible: !!root.sleep && root.evidenceShown
        width: parent.width
        spacing: Commons.Style.spacing.labelGap

        readonly property var proof: root.sleep ? root.sleep.records[root.sleep.records.length - 1] : null

        function pair(key, before, after) {
          function word(value) { return value === null || value === undefined ? words.t("evidence.unknown") : words.t(key + "." + value) }
          if (before === after) return word(before)
          return words.t("panel.change").arg(word(before)).arg(word(after))
        }
        function side(snapshot, name) {
          if (!snapshot || snapshot[name] === null || snapshot[name] === undefined) return null
          return name === "ac" ? (snapshot.ac ? "on" : "off") : snapshot.lid
        }

        PanelSectionHeader {
          text: words.t("evidence.title")
          foreground: root.foreground
          fontFamily: root.fontFamily
          bottomPadding: Commons.Style.space(4)
        }
        Fact {
          label: words.t("evidence.kind")
          value: root.sleep ? words.kind(root.sleep) : ""
        }
        Fact {
          visible: !!root.sleep && root.sleep.deepSeconds !== null
          label: words.t("evidence.deep")
          value: visible ? words.t("evidence.deepOf").arg(words.duration(root.sleep.deepSeconds)).arg(words.duration(root.sleep.deepOf)) : ""
        }
        Fact {
          label: words.t("evidence.lid")
          value: evidence.proof ? evidence.pair("lid", evidence.side(root.sleep.records[0].before, "lid"), evidence.side(evidence.proof.after, "lid")) : ""
        }
        Fact {
          label: words.t("evidence.charger")
          value: evidence.proof ? evidence.pair("charger", evidence.side(root.sleep.records[0].before, "ac"), evidence.side(evidence.proof.after, "ac")) : ""
        }
        Fact {
          label: words.t("evidence.irq")
          value: !evidence.proof ? "" : evidence.proof.irq !== "" ? evidence.proof.irq : words.t(evidence.proof.after ? "evidence.none" : "evidence.unknown")
        }
        Fact {
          label: words.t("evidence.sources")
          value: {
            if (!evidence.proof) return ""
            if (evidence.proof.sources.length === 0) return words.t(evidence.proof.after ? "evidence.none" : "evidence.unknown")
            return evidence.proof.sources.map(function(s) { return words.cause({ id: s.kind, name: s.name }) }).join(", ")
          }
        }
        Fact {
          visible: value !== ""
          label: words.t("evidence.failure")
          value: root.sleep && root.sleep.failure ? [root.sleep.failure.step, root.sleep.failure.device].filter(function(s) { return s !== "" }).join(" · ") : ""
        }
        Fact {
          visible: value !== ""
          label: words.t("evidence.kernel")
          value: root.sleep && root.sleep.failure ? root.sleep.failure.text : ""
        }
        Fact {
          visible: !!evidence.proof && !!evidence.proof.clockStep
          label: words.t("evidence.clock")
          value: visible ? (evidence.proof.clockStep < 0 ? "−" : "+") + words.duration(Math.abs(evidence.proof.clockStep)) : ""
        }
      }

      Button {
        visible: !!root.sleep
        width: parent.width
        bordered: true
        focusable: false
        foreground: root.foreground
        fontFamily: root.fontFamily
        iconText: root.evidenceShown ? "󰅃" : "󰅀"
        text: words.t(root.evidenceShown ? "history.back" : "history.evidence")
        onClicked: root.evidenceShown = !root.evidenceShown

        Label {
          anchors.right: parent.right
          anchors.rightMargin: Commons.Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: "󰌑"
          color: root.dim
        }
      }
    }
  }
}
