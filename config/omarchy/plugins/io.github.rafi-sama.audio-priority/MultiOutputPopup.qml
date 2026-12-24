import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Priority.js" as Priority

// Quick simultaneous-output picker opened by right-clicking the bar icon.
Column {
  id: content

  property var service: null
  required property var strings
  property color foreground: Commons.Color.popups.text
  property string fontFamily: Style.font.family
  readonly property color dim: Util.alpha(foreground, 0.78)

  readonly property var connectedOutputs: {
    if (!service) return []
    return service.output.rows.filter(function(r) { return r.connected })
  }
  readonly property var bluetoothOutputs: connectedOutputs.filter(function(r) { return r.via === "bluetooth" })
  readonly property bool allBluetoothSelected: bluetoothOutputs.length >= 2 && bluetoothOutputs.every(function(r) {
    return content.isSelected(r.id)
  })
  readonly property int selectedCount: service ? service.multiOutputDevices.length : 0

  function isSelected(id) {
    return !!service && service.multiOutputIds.indexOf(id) >= 0
  }

  width: parent ? parent.width : Style.space(320)
  spacing: Style.spacing.md

  // Header
  Item {
    width: parent.width
    implicitHeight: Math.max(headerText.implicitHeight, headerAction.visible ? headerAction.implicitHeight : 0)

    Column {
      id: headerText
      anchors.left: parent.left
      anchors.right: headerAction.visible ? headerAction.left : parent.right
      anchors.rightMargin: headerAction.visible ? Style.spacing.md : 0
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.spacing.xxs

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: content.strings.t("multi.title")
        color: content.foreground
        font.family: content.fontFamily
        font.pixelSize: Style.font.subtitle
        font.bold: true
        elide: Text.ElideRight
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: !content.service || !content.service.available
          ? content.strings.t("unavailable")
          : content.service.multiOutputActive
            ? content.strings.t("multi.active").arg(Commons.I18n.formatNumber(content.selectedCount))
            : content.connectedOutputs.length < 2
              ? content.strings.t("multi.needTwo")
              : content.strings.t("multi.pick")
        color: content.dim
        font.family: content.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }

    Button {
      id: headerAction
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      visible: !!content.service && (content.service.multiOutputActive || (content.bluetoothOutputs.length >= 2 && !content.allBluetoothSelected))
      text: content.service && content.service.multiOutputActive
        ? content.strings.t("multi.off")
        : content.strings.t("multi.allBluetooth")
      bordered: true
      verticalPadding: Style.spacing.xs
      foreground: content.foreground
      fontFamily: content.fontFamily
      fontSize: Style.font.bodySmall
      onClicked: {
        if (!content.service) return
        if (content.service.multiOutputActive) content.service.clearMultiOutput()
        else content.service.selectAllBluetoothMultiOutput()
      }
    }
  }

  PanelSeparator {
    width: parent.width
    foreground: content.foreground
  }

  // Empty / single-device message
  Text {
    visible: content.connectedOutputs.length === 0
    width: parent.width
    textFormat: Text.PlainText
    text: content.strings.t("output.empty")
    color: content.dim
    font.family: content.fontFamily
    font.pixelSize: Style.font.body
    wrapMode: Text.Wrap
  }

  // Connected output list
  Column {
    visible: content.connectedOutputs.length > 0
    width: parent.width
    spacing: Style.spacing.xs

    Repeater {
      model: content.connectedOutputs

      CursorSurface {
        id: rowItem
        required property var modelData
        readonly property bool checked: content.isSelected(modelData.id)

        width: parent.width
        implicitHeight: Math.ceil(rowNameMetrics.height + rowMetaMetrics.height) + Style.spacing.xxs + Style.spacing.lg
        foreground: content.foreground
        hasCursor: rowMouse.containsMouse
        current: checked

        FontMetrics { id: rowNameMetrics; font.family: content.fontFamily; font.pixelSize: Style.font.body }
        FontMetrics { id: rowMetaMetrics; font.family: content.fontFamily; font.pixelSize: Style.font.caption }

        Text {
          id: rowIcon
          anchors.left: parent.left
          anchors.leftMargin: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(22)
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: Priority.GLYPHS[rowItem.modelData.icon] || "󰓃"
          color: content.foreground
          font.family: content.fontFamily
          font.pixelSize: Style.font.iconLarge
        }

        Column {
          anchors.left: rowIcon.right
          anchors.leftMargin: Style.spacing.md
          anchors.right: rowSwitch.left
          anchors.rightMargin: Style.spacing.md
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xxs

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: rowItem.modelData.name
            color: content.foreground
            font.family: content.fontFamily
            font.pixelSize: Style.font.body
            font.bold: rowItem.checked
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: rowItem.modelData.via !== "other"
              ? content.strings.t("via." + rowItem.modelData.via)
              : content.strings.t("status.connected")
            color: content.dim
            font.family: content.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        MouseArea {
          id: rowMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: content.service?.toggleMultiOutputDevice(rowItem.modelData.id)
        }

        ToggleSwitch {
          id: rowSwitch
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          checked: rowItem.checked
          foreground: content.foreground
          onToggled: content.service?.toggleMultiOutputDevice(rowItem.modelData.id)
          Accessible.role: Accessible.CheckBox
          Accessible.name: rowItem.modelData.name
          Accessible.checked: checked
        }
      }
    }
  }

  // Secondary quick action when active and more Bluetooth devices exist
  Button {
    visible: !!content.service && content.service.multiOutputActive && content.bluetoothOutputs.length >= 2 && !content.allBluetoothSelected
    width: parent.width
    text: content.strings.t("multi.allBluetooth")
    bordered: true
    verticalPadding: Style.spacing.xs
    foreground: content.foreground
    fontFamily: content.fontFamily
    fontSize: Style.font.bodySmall
    onClicked: content.service?.selectAllBluetoothMultiOutput()
  }

  Text {
    width: parent.width
    textFormat: Text.PlainText
    text: content.strings.t("multi.hint")
    color: content.dim
    font.family: content.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.Wrap
  }
}
