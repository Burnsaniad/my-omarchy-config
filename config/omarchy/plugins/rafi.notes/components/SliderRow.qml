import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A named setting on a slider. The value is written when the slider is let go
// of, not on every step of a drag, which would rewrite shell.json each time.
//
// The wheel and the touchpad never change it: a pointer that happens to be over
// a slider while the sheet is scrolled must not change a setting.
Column {
  id: root

  property string label: ""
  property real value: 0
  property real minimum: 0
  property real maximum: 1
  property real step: 1
  property bool integer: true
  // What to say for a value, as a function.
  property var describe: function(value) { return String(value) }

  // The slider itself, for the development preview's checks.
  readonly property alias slider: slider

  signal committed(real value)

  spacing: Style.spacing.xxs

  // The shell's slider changes its value on the wheel, so the wheel is taken
  // from over it and given to what scrolls the sheet.
  function scrollPage(wheel) {
    var page = root.parent
    while (page && !(page instanceof Flickable)) page = page.parent
    if (!page) return
    var delta = wheel.pixelDelta.y * Style.touchpadScrollFactor
      || wheel.angleDelta.y / 120 * Style.space(48) * 3
    var lowest = Math.max(0, page.contentHeight - page.height)
    page.contentY = Math.max(0, Math.min(lowest, page.contentY - delta))
  }

  Item {
    width: root.width
    height: name.implicitHeight

    Text {
      id: name
      anchors.left: parent.left
      textFormat: Text.PlainText
      text: root.label
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
    Text {
      anchors.right: parent.right
      textFormat: Text.PlainText
      text: root.describe(slider.liveValue)
      color: Qt.alpha(Commons.Color.popups.text, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }

  Item {
    width: root.width
    height: slider.height

    PanelSlider {
      id: slider
      width: parent.width
      value: root.value
      minimum: root.minimum
      maximum: root.maximum
      step: root.step
      integer: root.integer
      trackColor: Qt.alpha(Commons.Color.popups.text, 0.2)
      fillColor: Commons.Color.popups.text
      knobColor: Commons.Color.popups.text
      onReleased: function(value) { root.committed(value) }
    }
    // No buttons: pressing and dragging go through to the slider.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.NoButton
      onWheel: function(wheel) {
        root.scrollPage(wheel)
        wheel.accepted = true
      }
    }
  }
}
