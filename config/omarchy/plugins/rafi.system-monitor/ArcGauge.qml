import QtQuick
import qs.Commons
import qs.Commons as Commons

Item {
  id: root

  property string title: ""
  property string percentText: "—"
  property string subText: ""
  property real value: 0
  property color accentColor: Commons.Color.accent
  property color trackColor: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.14)
  property color foreground: Commons.Color.popups.text
  property color muted: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.65)
  property color subColor: muted
  property string fontFamily: Style.font.family
  property bool active: true

  property real animatedValue: Math.max(0, Math.min(100, value))
  Behavior on animatedValue {
    enabled: root.active
    NumberAnimation {
      duration: Style.duration(280)
      easing.type: Easing.OutCubic
    }
  }

  implicitWidth: Style.space(96)
  implicitHeight: Style.space(96)

  onActiveChanged: if (active) canvas.requestPaint()
  onAnimatedValueChanged: if (active) canvas.requestPaint()
  onAccentColorChanged: if (active) canvas.requestPaint()
  onTrackColorChanged: if (active) canvas.requestPaint()
  onWidthChanged: if (active) canvas.requestPaint()
  onHeightChanged: if (active) canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var w = width
      var h = height
      if (w <= 4 || h <= 4) return

      var cx = w / 2
      var cy = h / 2
      var lineW = Math.max(2, Style.spaceReal(4))
      var r = Math.min(w, h) / 2 - lineW
      if (r <= 2) return

      // 270-degree open-bottom arc: starts at 135 deg, sweeps clockwise to 405 deg
      var startRad = (135 * Math.PI) / 180
      var fullSweep = (270 * Math.PI) / 180
      var endRad = startRad + fullSweep

      ctx.lineWidth = lineW
      ctx.lineCap = "round"

      ctx.beginPath()
      ctx.arc(cx, cy, r, startRad, endRad, false)
      ctx.strokeStyle = root.trackColor
      ctx.stroke()

      var frac = Math.max(0, Math.min(1, root.animatedValue / 100))
      if (frac > 0.005) {
        ctx.beginPath()
        ctx.arc(cx, cy, r, startRad, startRad + fullSweep * frac, false)
        ctx.strokeStyle = root.accentColor
        ctx.stroke()
      }
    }
  }

  Column {
    anchors.centerIn: parent
    width: parent.width - Style.space(20)
    spacing: Style.space(1)

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: root.title
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: root.percentText
      color: root.accentColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.heading
      font.bold: true
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      visible: root.subText !== ""
      textFormat: Text.PlainText
      text: root.subText
      color: root.subColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
    }
  }
}
