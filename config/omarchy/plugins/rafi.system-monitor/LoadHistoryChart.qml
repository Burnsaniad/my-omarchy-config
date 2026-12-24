import QtQuick
import qs.Commons
import qs.Commons as Commons

Item {
  id: root

  property var samples: []
  property int samplesVersion: 0
  property int maxPoints: 60
  property real maxValue: 100
  property bool autoScale: false
  property real minAutoScaleMax: 10240
  property bool showGrid: false
  property bool showBaseline: true
  property real fillTopAlpha: 0.22
  property real fillBottomAlpha: 0.04
  property real lineWidth: Style.spaceReal(1.6)
  property color accentColor: Commons.Color.accent
  property color gridColor: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08)
  property bool active: true

  implicitHeight: Style.space(32)

  onActiveChanged: if (active) canvas.requestPaint()
  onSamplesVersionChanged: if (active) canvas.requestPaint()
  onMaxValueChanged: if (active) canvas.requestPaint()
  onAccentColorChanged: if (active) canvas.requestPaint()
  onGridColorChanged: if (active) canvas.requestPaint()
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

      var padTop = Style.spaceReal(3)
      var padBot = Style.spaceReal(2)
      var plotH = Math.max(4, h - padTop - padBot)
      var baseY = padTop + plotH

      ctx.strokeStyle = root.gridColor
      ctx.lineWidth = 1

      if (root.showGrid) {
        for (var g = 1; g <= 2; g++) {
          var gy = Math.round(padTop + plotH * (g / 3)) + 0.5
          ctx.beginPath()
          ctx.moveTo(0, gy)
          ctx.lineTo(w, gy)
          ctx.stroke()
        }
      }

      if (root.showBaseline) {
        ctx.beginPath()
        ctx.moveTo(0, Math.round(baseY) + 0.5)
        ctx.lineTo(w, Math.round(baseY) + 0.5)
        ctx.stroke()
      }

      var pts = root.samples || []
      if (pts.length === 0) return

      var peak = root.maxValue > 0 ? root.maxValue : 100
      if (root.autoScale) {
        var maxSample = 0
        for (var m = 0; m < pts.length; m++) {
          var sv = Number(pts[m]) || 0
          if (sv > maxSample) maxSample = sv
        }
        peak = Math.max(root.minAutoScaleMax, maxSample * 1.15)
      }

      var count = Math.max(2, root.maxPoints)
      var stepX = w / (count - 1)
      var startIdx = Math.max(0, count - pts.length)

      var coords = []
      var sliceStart = pts.length > count ? pts.length - count : 0
      for (var i = sliceStart; i < pts.length; i++) {
        var val = Math.max(0, Math.min(peak, Number(pts[i]) || 0))
        var px = (startIdx + (i - sliceStart)) * stepX
        var py = padTop + plotH * (1 - val / peak)
        coords.push({ x: px, y: py })
      }
      if (coords.length === 1) {
        coords.unshift({ x: Math.max(0, coords[0].x - stepX), y: coords[0].y })
      }

      // Area fill under the line
      var grad = ctx.createLinearGradient(0, padTop, 0, baseY)
      grad.addColorStop(0, Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, root.fillTopAlpha))
      grad.addColorStop(1, Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, root.fillBottomAlpha))

      ctx.beginPath()
      ctx.moveTo(coords[0].x, baseY)
      for (var j = 0; j < coords.length; j++) {
        ctx.lineTo(coords[j].x, coords[j].y)
      }
      ctx.lineTo(coords[coords.length - 1].x, baseY)
      ctx.closePath()
      ctx.fillStyle = grad
      ctx.fill()

      // Stroke line
      ctx.beginPath()
      ctx.moveTo(coords[0].x, coords[0].y)
      for (var k = 1; k < coords.length; k++) {
        ctx.lineTo(coords[k].x, coords[k].y)
      }
      ctx.strokeStyle = root.accentColor
      ctx.lineWidth = Math.max(1.25, root.lineWidth)
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      ctx.stroke()
    }
  }
}
