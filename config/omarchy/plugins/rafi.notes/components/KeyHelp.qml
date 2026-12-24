import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib/Keymap.mjs" as Keymap
import "../lib/Glyphs.mjs" as Glyphs

// The cheatsheet, over the board. A click outside the card closes it; the keys
// that do are the board's.
Item {
  id: root

  required property var strings
  required property string family
  property string prefix: ""

  readonly property color ink: Commons.Color.popups.text
  readonly property bool twoColumns: width >= Style.space(640)

  signal closeRequested()

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    hoverEnabled: true
    onClicked: root.closeRequested()
    onWheel: function(wheel) { wheel.accepted = true }
  }

  component Section: Column {
    id: section
    required property var modelData
    spacing: Style.space(6)

    Text {
      width: section.width
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      text: section.modelData.prefix === true
        ? root.strings.t(section.modelData.title).arg(Keymap.label(root.prefix))
        : root.strings.t(section.modelData.title)
      color: Commons.Color.accent
      font.family: root.family
      font.pixelSize: Style.space(13)
      font.weight: Font.DemiBold
    }

    Repeater {
      model: section.modelData.rows

      Item {
        id: line
        required property var modelData
        width: section.width
        height: Math.max(keys.implicitHeight, does.implicitHeight)

        Text {
          id: keys
          width: Style.space(132)
          textFormat: Text.PlainText
          text: line.modelData.keys
          color: root.ink
          font.family: Style.font.family
          font.pixelSize: Style.space(12)
          font.bold: true
        }
        Text {
          id: does
          anchors.left: keys.right
          anchors.leftMargin: Style.space(8)
          anchors.right: parent.right
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: root.strings.t(line.modelData.text)
          color: Qt.alpha(root.ink, 0.72)
          font.family: root.family
          font.pixelSize: Style.space(13)
        }
      }
    }
  }

  Rectangle {
    id: card
    anchors.horizontalCenter: parent.horizontalCenter
    width: Math.min(parent.width, Style.space(root.twoColumns ? 720 : 420))
    height: Math.min(parent.height, body.implicitHeight + head.height + Style.space(60))
    radius: Style.space(18)
    color: Commons.Color.popups.background
    border.width: Math.max(1, Style.space(1))
    border.color: Qt.alpha(root.ink, 0.12)

    MouseArea { anchors.fill: parent }

    Item {
      id: head
      x: Style.space(24)
      y: Style.space(18)
      width: parent.width - 2 * x
      height: Style.space(30)

      Text {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.strings.t("keys.title")
        color: root.ink
        font.family: root.family
        font.pixelSize: Style.space(18)
        font.weight: Font.DemiBold
      }
      ToolButton {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        ink: root.ink
        glyph: Glyphs.CLOSE
        hint: root.strings.t("action.close")
        onClicked: root.closeRequested()
      }
    }

    // On a short screen the list scrolls inside the card.
    Flickable {
      id: scroller
      anchors.top: head.bottom
      anchors.topMargin: Style.space(12)
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(18)
      x: Style.space(24)
      width: parent.width - 2 * x
      clip: true
      contentWidth: width
      contentHeight: body.implicitHeight
      boundsBehavior: Flickable.StopAtBounds

      WheelScroll {
        flickable: scroller
        stepHeight: Style.space(32)
      }

      // The keys after the prefix on one side, the rest on the other.
      Grid {
        id: body
        width: scroller.width
        columns: root.twoColumns ? 2 : 1
        columnSpacing: Style.space(28)
        rowSpacing: Style.space(18)

        readonly property real columnWidth: root.twoColumns ? (width - columnSpacing) / 2 : width

        Section {
          width: body.columnWidth
          modelData: Keymap.SHEET[0]
        }
        Column {
          width: body.columnWidth
          spacing: Style.space(18)

          Repeater {
            model: Keymap.SHEET.slice(1)

            Section { width: body.columnWidth }
          }
          Text {
            width: body.columnWidth
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            text: root.strings.t("keys.global")
            color: Qt.alpha(root.ink, 0.6)
            font.family: root.family
            font.pixelSize: Style.space(12)
          }
        }
      }
    }
  }
}
