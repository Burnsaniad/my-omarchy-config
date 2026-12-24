import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib/Palette.mjs" as Palette

// One color to set: its swatch, which opens a picker, and its "#rrggbb" field.
Column {
  id: root

  property string label: ""
  // The color in use, as "#rrggbb".
  property string value: "#000000"
  property bool expanded: false
  readonly property bool typing: field.activeFocus

  // A color was chosen: typed and entered, or let go of on the picker.
  signal picked(string hex)
  signal keysRequested()

  // The picker's own position, which a color cannot always give back: black
  // has no hue, and gray no saturation to remember it by.
  property real hue: 0
  property real saturation: 0
  property real brightness: 0
  readonly property string pickedColor: Palette.fromHsv(hue, saturation, brightness)

  function follow() {
    if (Palette.fromHsv(hue, saturation, brightness) === value) return
    var hsv = Palette.toHsv(value)
    if (hsv.s > 0 && hsv.v > 0) hue = hsv.h
    saturation = hsv.s
    brightness = hsv.v
  }

  onValueChanged: follow()
  Component.onCompleted: follow()

  spacing: Style.spacing.md

  Item {
    width: root.width
    height: field.implicitHeight

    Text {
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: root.label
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }

    Row {
      anchors.right: parent.right
      spacing: Style.spacing.md

      Rectangle {
        width: field.height
        height: field.height
        radius: Style.cornerRadius
        color: root.value
        border.width: Math.max(1, Style.space(1))
        border.color: Qt.alpha(Commons.Color.popups.text, root.expanded ? 1 : 0.35)

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.expanded = !root.expanded
        }
      }

      TextField {
        id: field
        width: Style.space(96)
        foreground: Commons.Color.popups.text
        verticalPadding: Style.space(4)
        maximumLength: 9
        Binding on text {
          when: !field.activeFocus
          value: root.value
          restoreMode: Binding.RestoreNone
        }
        onEditingFinished: {
          var hex = Palette.normalizeHex(text)
          if (hex !== "" && hex !== root.value) root.picked(hex)
        }
        onAccepted: {
          focus = false
          root.keysRequested()
        }
        Keys.onEscapePressed: {
          text = root.value
          focus = false
          root.keysRequested()
        }
      }
    }
  }

  // Saturation across, brightness up, and the hue on the strip below.
  Rectangle {
    id: square
    visible: root.expanded
    width: root.width
    height: Style.space(110)
    color: Palette.fromHsv(root.hue, 1, 1)

    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: "#ffffffff" }
        GradientStop { position: 1; color: "#00ffffff" }
      }
    }
    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        GradientStop { position: 0; color: "#00000000" }
        GradientStop { position: 1; color: "#ff000000" }
      }
    }
    Rectangle {
      x: root.saturation * square.width - width / 2
      y: (1 - root.brightness) * square.height - height / 2
      width: Style.space(10)
      height: width
      radius: width / 2
      color: root.pickedColor
      border.width: Math.max(2, Style.space(2))
      border.color: root.brightness > 0.5 ? "#000000" : "#ffffff"
    }
    MouseArea {
      anchors.fill: parent
      preventStealing: true
      cursorShape: Qt.CrossCursor
      function move(mouse) {
        root.saturation = Math.max(0, Math.min(1, mouse.x / width))
        root.brightness = 1 - Math.max(0, Math.min(1, mouse.y / height))
      }
      onPressed: function(mouse) { move(mouse) }
      onPositionChanged: function(mouse) { move(mouse) }
      onReleased: root.picked(root.pickedColor)
    }
  }

  Rectangle {
    id: strip
    visible: root.expanded
    width: root.width
    height: Style.space(14)
    gradient: Gradient {
      orientation: Gradient.Horizontal
      GradientStop { position: 0.0; color: "#ff0000" }
      GradientStop { position: 0.167; color: "#ffff00" }
      GradientStop { position: 0.333; color: "#00ff00" }
      GradientStop { position: 0.5; color: "#00ffff" }
      GradientStop { position: 0.667; color: "#0000ff" }
      GradientStop { position: 0.833; color: "#ff00ff" }
      GradientStop { position: 1.0; color: "#ff0000" }
    }

    Rectangle {
      x: root.hue / 360 * strip.width - width / 2
      y: -Style.space(2)
      width: Style.space(6)
      height: strip.height + Style.space(4)
      color: "transparent"
      border.width: Math.max(2, Style.space(2))
      border.color: Commons.Color.popups.text
    }
    MouseArea {
      anchors.fill: parent
      preventStealing: true
      function move(mouse) { root.hue = Math.max(0, Math.min(359.9, mouse.x / width * 360)) }
      onPressed: function(mouse) { move(mouse) }
      onPositionChanged: function(mouse) { move(mouse) }
      onReleased: root.picked(root.pickedColor)
    }
  }
}
