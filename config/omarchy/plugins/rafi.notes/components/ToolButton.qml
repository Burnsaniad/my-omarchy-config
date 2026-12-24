import QtQuick
import qs.Commons
import qs.Ui

// A small square button with a glyph, drawn in the colors of whatever it is
// on: a note's paper has no use for the theme's own button colors.
Rectangle {
  id: root

  property string glyph: ""
  property color ink: "#000000"
  // What the button does, for its tooltip.
  property string hint: ""
  property bool active: false
  // The glyph's color under the pointer, when it should warn.
  property color hoverInk: ink

  signal clicked()

  width: Style.space(26)
  height: width
  radius: Style.space(7)
  color: Qt.alpha(root.ink, area.pressed ? 0.18 : area.containsMouse ? 0.11 : root.active ? 0.09 : 0)

  Text {
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: root.glyph
    color: area.containsMouse ? root.hoverInk : Qt.alpha(root.ink, root.active ? 1 : 0.72)
    font.family: Style.font.family
    font.pixelSize: Style.space(14)
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: root.clicked()
  }

  // Made while the pointer is on the button: a tooltip is a popup of its own,
  // too much to keep for every button of every note.
  Loader {
    anchors.fill: parent
    active: area.containsMouse && root.hint !== ""
    sourceComponent: Item {
      PanelToolTip {
        visible: true
        text: root.hint
      }
    }
  }
}
