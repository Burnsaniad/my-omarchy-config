import QtQuick
import qs.Commons
import qs.Commons as Commons
import "../lib/Keymap.mjs" as Keymap

// The strip under the board while it waits for the key after the prefix, or
// while it has something short to say.
Rectangle {
  id: root

  required property var strings
  required property string family
  property string prefix: ""
  // Words to show instead of the keys.
  property string message: ""
  // The widest it may be; a longer line is drawn smaller.
  property real room: 10000

  readonly property color ink: Commons.Color.popups.text
  readonly property real pad: Style.space(14)
  readonly property real shrink: Math.min(1, (room - 2 * pad) / Math.max(1, line.implicitWidth))

  width: line.implicitWidth * shrink + 2 * pad
  height: line.implicitHeight * shrink + Style.space(18)
  radius: Style.space(12)
  color: Commons.Color.popups.background
  border.width: Math.max(1, Style.space(1))
  border.color: Qt.alpha(Commons.Color.accent, 0.7)

  // A key of the strip, as a keycap.
  component Cap: Rectangle {
    id: cap
    property string text: ""
    property color tint: root.ink
    anchors.verticalCenter: parent.verticalCenter
    width: Math.max(height, capText.implicitWidth + Style.space(12))
    height: capText.implicitHeight + Style.space(4)
    radius: Style.space(5)
    color: Qt.alpha(cap.tint, 0.16)

    Text {
      id: capText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: cap.text
      color: cap.tint
      font.family: Style.font.family
      font.pixelSize: Style.space(12)
      font.bold: true
    }
  }

  component Words: Text {
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    color: root.ink
    font.family: root.family
    font.pixelSize: Style.space(13)
  }

  Row {
    id: line
    anchors.centerIn: parent
    scale: root.shrink
    spacing: Style.space(14)

    Cap {
      visible: root.message === ""
      text: Keymap.label(root.prefix)
      tint: Commons.Color.accent
    }

    Repeater {
      model: root.message === "" ? Keymap.HINTS : []

      Row {
        required property var modelData
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)
        Cap { text: modelData.keys }
        Words { text: root.strings.t(modelData.text) }
      }
    }

    Words {
      visible: root.message !== ""
      text: root.message
    }
  }
}
