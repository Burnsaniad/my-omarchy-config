import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Item {
  id: cardRoot
  visible: !!(notificationData && notificationData.key)

  property var notificationData: ({})
  property bool isRead: false
  property bool isPinned: false
  property bool isSnoozed: false
  property bool isGroupHeader: false
  property bool isGroupChild: false
  property int groupExtraCount: 0
  property int groupDismissableCount: 0
  property bool groupExpanded: false
  property int nowSec: 0
  property string boundKey: ""
  property bool firstButtonCopied: false
  property string manageScript: decodeURIComponent(Qt.resolvedUrl("manage.py").toString().replace(/^file:\/\//, ""))

  signal dismissed(string key)
  signal dismissGroupRequested(string appName, string sectionName)
  signal selectRequested()
  signal actionTriggered(string key, string actionId)
  signal snoozeMenuRequested(var anchorItem, string key, bool isSnoozed, real localX, real localY)
  signal moreMenuRequested(var anchorItem, string key, var actions)
  signal wakeRequested(string key)
  signal pinToggled(string key)
  signal muteAppRequested(string appName)
  signal groupToggleRequested(string appName, string sectionName)
  signal appFilterRequested(string appName)
  signal copiedToastRequested(string message)
  signal tooltipRequested(var anchorItem, string text)
  signal tooltipHidden(var anchorItem)

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function tModel(key, params) {
    if (key === "copyCode") return strings.t("copyCode").arg(params && params.code !== undefined ? params.code : "")
    if (key === "openApp") return strings.t("openApp").arg(params && params.app !== undefined ? params.app : "")
    if (key === "minutesAgo") return strings.tn("minutesAgo", params.count).arg(params.count)
    if (key === "hoursAgo") return strings.tn("hoursAgo", params.count).arg(params.count)
    if (key === "daysAgo") return strings.tn("daysAgo", params.count).arg(params.count)
    return strings.t(key)
  }

  Timer {
    id: firstCopyResetTimer
    interval: 1200
    repeat: false
    onTriggered: cardRoot.firstButtonCopied = false
  }

  readonly property color foreground: Commons.Color.foreground
  readonly property color dimColor: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.65)
  readonly property color cardBg: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.055)
  readonly property color cardBorder: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.12)
  readonly property color hoverBg: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.09)

  readonly property var cardActions: Model.getCardActions(notificationData, tModel)
  readonly property bool hasProgress: !!(notificationData && typeof notificationData.progress === "number" && notificationData.progress >= 0 && notificationData.progress <= 100)

  readonly property string resolvedIcon: {
    if (!notificationData) return ""
    var raw = String(notificationData.appIcon || "")
    if (!raw) return ""
    return raw.charAt(0) === "/" ? ("file://" + raw) : Quickshell.iconPath(raw, true)
  }

  readonly property string resolvedPreviewImage: {
    if (!notificationData || !notificationData.image) return ""
    var img = String(notificationData.image)
    if (!img || img === resolvedIcon) return ""
    return img
  }

  readonly property color urgencyStripeColor: {
    if (notificationData && notificationData.urgency === 2) return Commons.Color.urgent
    if (!cardRoot.isRead) return Commons.Color.accent
    return Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.2)
  }

  // Delegate z-stacking on hover
  z: cardHover.hovered ? 10 : 0

  // Reset animations only when delegate is bound to a different notification key
  onNotificationDataChanged: {
    const k = (notificationData && notificationData.key) ? String(notificationData.key) : ""
    if (k === boundKey) return
    boundKey = k
    slideOutAnim.stop()
    returnAnim.stop()
    dismissWatchdog.stop()
    firstCopyResetTimer.stop()
    cardRoot.firstButtonCopied = false
    cardRect.x = 0
    cardRoot.scale = 1.0
    cardRoot.opacity = 1.0
    cardRoot.isDismissing = false
  }

  function openSnooze(anchorItem, localX, localY) {
    const key = cardRoot.notificationData ? String(cardRoot.notificationData.key || "") : ""
    if (!key) return
    cardRoot.snoozeMenuRequested(
      anchorItem || snoozeBtn,
      key,
      cardRoot.isSnoozed,
      localX === undefined ? -1 : localX,
      localY === undefined ? -1 : localY
    )
  }

  function openMore() {
    const key = cardRoot.notificationData ? String(cardRoot.notificationData.key || "") : ""
    const moreActs = (cardRoot.cardActions && cardRoot.cardActions.more) || []
    if (!key || moreActs.length === 0) return
    cardRoot.moreMenuRequested(moreBtn, key, moreActs)
  }

  // Default notification action on card body click
  function runDefaultAction() {
    const key = cardRoot.notificationData ? cardRoot.notificationData.key : ""
    if (!key) return false
    if (cardRoot.isSnoozed) {
      cardRoot.wakeRequested(key)
      return true
    }
    cardRoot.actionTriggered(key, "default")
    return true
  }

  // First button execution helper (for keyboard Enter)
  function runFirstButton() {
    const key = cardRoot.notificationData ? String(cardRoot.notificationData.key || "") : ""
    if (cardRoot.isSnoozed) {
      if (key) cardRoot.wakeRequested(key)
      return true
    }

    if (cardActions && cardActions.direct && cardActions.direct.length > 0) {
      const act = cardActions.direct[0]
      if (act.kind === "code") {
        executeCodeCopy(String(act.value))
        cardRoot.firstButtonCopied = true
        firstCopyResetTimer.restart()
        cardRoot.copiedToastRequested(strings.t("copiedText"))
        return true
      } else if (act.kind === "url") {
        return executeUrlOpen(String(act.value))
      } else if (act.kind === "app") {
        cardRoot.actionTriggered(key, "default_open_app")
        return true
      } else {
        cardRoot.actionTriggered(key, String(act.id))
        return true
      }
    }

    // Default action fallback (execArgv or app focus)
    if (cardRoot.notificationData && (cardRoot.notificationData.execArgv || cardRoot.notificationData.app)) {
      cardRoot.actionTriggered(key, "default")
      return true
    }
    return false
  }

  function executeCodeCopy(codeVal) {
    if (!codeVal) return
    const key = cardRoot.notificationData ? String(cardRoot.notificationData.key || "") : ""
    if (key && cardRoot.manageScript) {
      Quickshell.execDetached(["python3", cardRoot.manageScript, "copy-code", "--", key])
      return
    }
    Quickshell.execDetached(["wl-copy", "--sensitive", "--", codeVal])
  }

  function executeUrlOpen(urlVal) {
    const safeUrl = Model.sanitizeUrl(urlVal)
    if (safeUrl) {
      Quickshell.execDetached(["omarchy-launch-browser", safeUrl])
      return true
    }
    return false
  }

  function copyPrimaryText() {
    if (cardActions && cardActions.direct) {
      for (let i = 0; i < cardActions.direct.length; i++) {
        if (cardActions.direct[i].kind === "code" && cardActions.direct[i].value) {
          executeCodeCopy(String(cardActions.direct[i].value))
          cardRoot.firstButtonCopied = (i === 0)
          if (i === 0) firstCopyResetTimer.restart()
          return String(cardActions.direct[i].value)
        }
      }
    }
    const parts = []
    if (notificationData && notificationData.summary) parts.push(String(notificationData.summary))
    if (notificationData && notificationData.body) parts.push(String(notificationData.body))
    const text = parts.join("\n").trim()
    if (!text) return ""
    Quickshell.execDetached(["wl-copy", "--", text])
    return text
  }

  function openPrimaryLink() {
    if (cardActions && cardActions.direct) {
      for (let i = 0; i < cardActions.direct.length; i++) {
        if (cardActions.direct[i].kind === "url" && cardActions.direct[i].value) {
          return executeUrlOpen(String(cardActions.direct[i].value))
        }
      }
    }
    return runFirstButton()
  }

  // Dismiss animations
  property bool isDismissing: false

  function triggerDismiss(direction) {
    if (isDismissing) return
    isDismissing = true
    cardRoot.tooltipHidden(closeBtn)
    cardRoot.tooltipHidden(snoozeBtn)
    cardRoot.tooltipHidden(pinBtn)
    cardRoot.tooltipHidden(muteBtn)
    const dir = direction === undefined ? 1 : direction
    slideOutAnim.to = dir * (indentWrapper.width * 1.25)
    slideOutAnim.start()
  }

  NumberAnimation {
    id: slideOutAnim
    target: cardRect
    property: "x"
    duration: Style.duration(160)
    easing.type: Easing.OutCubic
    onFinished: {
      const key = cardRoot.notificationData ? String(cardRoot.notificationData.key || "") : ""
      if (key) {
        cardRoot.dismissed(key)
        dismissWatchdog.restart()
      } else {
        cardRoot.isDismissing = false
        cardRect.x = 0
      }
    }
  }

  Timer {
    id: dismissWatchdog
    interval: 600
    onTriggered: {
      if (cardRoot.isDismissing && cardRoot.visible) {
        cardRoot.isDismissing = false
        cardRect.x = 0
      }
    }
  }

  NumberAnimation {
    id: returnAnim
    target: cardRect
    property: "x"
    to: 0
    duration: Style.duration(140)
    easing.type: Easing.OutCubic
  }

  width: parent ? parent.width : Style.space(380)
  implicitHeight: cardRect.implicitHeight
  height: cardRect.implicitHeight

  // Separate indent container from swipe target so DragHandler/animations can never
  // break the group-child indent binding when a group shrinks or dissolves.
  Item {
    id: indentWrapper
    x: cardRoot.isGroupChild ? Style.space(12) : 0
    width: parent.width - x
    height: cardRect.implicitHeight

    // Swipe Action Background (Revealed under card when dragged)
    Rectangle {
      anchors.fill: parent
      radius: cardRect.radius
      clip: true
      color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
      border.color: Commons.Color.urgent
      border.width: 1
      visible: Math.abs(cardRect.x) > Style.space(10)

      Row {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: cardRect.x > 0 ? parent.left : undefined
        anchors.right: cardRect.x < 0 ? parent.right : undefined
        anchors.leftMargin: Style.space(16)
        anchors.rightMargin: Style.space(16)
        spacing: Style.space(6)
        opacity: Math.min(1, Math.max(0, (Math.abs(cardRect.x) - Style.space(16)) / Style.space(48)))

        Text {
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "\uf2ed"
          font.family: Style.font.family
          font.pixelSize: Style.space(14)
          color: Commons.Color.urgent
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: strings.t("dismiss")
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
          color: Commons.Color.urgent
        }
      }
    }

    // Card Outer Container
    Rectangle {
      id: cardRect
      x: 0
      width: parent.width
      implicitHeight: contentCol.implicitHeight + Style.space(24)
      height: implicitHeight
      radius: Math.max(10, Style.cornerRadius)
      opacity: 1.0 - Math.min(0.65, Math.abs(x) / (Math.max(1, indentWrapper.width) * 0.9))

      // Card background & keyboard selection highlight
      color: cardHover.hovered ? cardRoot.hoverBg : cardRoot.cardBg
      border.color: cardRoot.ListView.isCurrentItem
        ? Commons.Color.accent
        : (cardHover.hovered
           ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.45)
           : (cardRoot.isPinned ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35) : cardRoot.cardBorder))
      border.width: cardRoot.ListView.isCurrentItem ? 2 : 1
      clip: false

      Behavior on color {
        ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
      }
      Behavior on border.color {
        ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
      }

      HoverHandler {
        id: cardHover
        cursorShape: Qt.ArrowCursor
      }

      // DragHandler: horizontal swipe-to-dismiss gesture (xAxis only, vertical flick scrolls ListView freely)
      DragHandler {
        id: dragHandler
        target: cardRect
        xAxis.enabled: true
        yAxis.enabled: false
        cursorShape: Qt.ArrowCursor
        onActiveChanged: {
          if (!active) {
            const dist = Math.abs(cardRect.x)
            const vel = Math.abs(dragHandler.lastVelocityX)
            if (dist > Style.space(90) || vel > 600) {
              cardRoot.triggerDismiss(cardRect.x >= 0 ? 1 : -1)
            } else {
              returnAnim.start()
            }
          }
        }
        onCentroidChanged: {
          if (active) lastVelocityX = centroid.velocity.x
        }
        property real lastVelocityX: 0
      }

    // Left urgency stripe (thicker when unread)
    Rectangle {
      id: urgencyStripe
      width: cardRoot.isRead ? Style.space(3.5) : Style.space(5.5)
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      anchors.topMargin: cardRect.radius
      anchors.bottomMargin: cardRect.radius
      color: cardRoot.urgencyStripeColor
      radius: width / 2

      Behavior on width {
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
    }

    // Click handler on card body to select item and activate on click
    MouseArea {
      anchors.fill: parent
      z: -1
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      onClicked: function(mouse) {
        cardRoot.selectRequested()
        if (mouse.button === Qt.RightButton) {
          cardRoot.openSnooze(cardRect, mouse.x, mouse.y)
        } else {
          cardRoot.runDefaultAction()
        }
      }
      onPressAndHold: function(mouse) {
        cardRoot.selectRequested()
        cardRoot.openSnooze(cardRect, mouse.x, mouse.y)
      }
    }

    // Card Content Column
    Column {
      id: contentCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.leftMargin: Style.space(16)
      anchors.rightMargin: Style.space(14)
      anchors.topMargin: Style.space(12)
      spacing: Style.space(8)

      // ==================== TOP ROW: APP, BADGE, TIME & TOOLBAR ====================
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        // App Icon
        Rectangle {
          width: Style.space(22)
          height: Style.space(22)
          radius: Style.space(5)
          color: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.08)
          Layout.alignment: Qt.AlignVCenter

          Image {
            id: appImg
            anchors.fill: parent
            anchors.margins: Style.space(2)
            source: cardRoot.resolvedIcon
            sourceSize: Qt.size(Style.space(22), Style.space(22))
            visible: status === Image.Ready && cardRoot.resolvedIcon !== ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
          }

          Text {
            anchors.centerIn: parent
            visible: !appImg.visible
            textFormat: Text.PlainText
            text: Model.iconGlyphFor(cardRoot.notificationData)
            font.family: Style.font.family
            font.pixelSize: Style.space(13)
            color: (cardRoot.notificationData && cardRoot.notificationData.urgency === 2) ? Commons.Color.urgent : Commons.Color.accent
          }
        }

        // App Name (clickable to filter by app)
        Text {
          id: appNameText
          textFormat: Text.PlainText
          text: cardRoot.notificationData ? (cardRoot.notificationData.app || "") : ""
          font.family: Style.font.family
          font.pixelSize: Math.max(12, Style.font.body)
          font.bold: true
          font.underline: appNameMouse.containsMouse && text !== ""
          color: appNameMouse.containsMouse && text !== "" ? Commons.Color.accent : cardRoot.foreground
          elide: Text.ElideRight
          Layout.maximumWidth: Style.space(130)

          MouseArea {
            id: appNameMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: appNameText.text !== ""
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: cardRoot.appFilterRequested(appNameText.text)
          }
        }

        // Unread 6px Accent Dot
        Rectangle {
          visible: !cardRoot.isRead
          width: Style.space(6)
          height: Style.space(6)
          radius: width / 2
          color: Commons.Color.accent
          Layout.alignment: Qt.AlignVCenter
        }

        // Dot Separator
        Text {
          visible: !!(cardRoot.notificationData && cardRoot.notificationData.ts)
          textFormat: Text.PlainText
          text: "•"
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          color: cardRoot.dimColor
        }

        // Relative Timestamp
        Text {
          textFormat: Text.PlainText
          text: cardRoot.notificationData ? Model.formatRelativeTime(cardRoot.notificationData.ts, cardRoot.nowSec, cardRoot.tModel) : ""
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          color: cardRoot.dimColor
        }

        // Visual Pin Indicator
        Text {
          visible: cardRoot.isPinned
          textFormat: Text.PlainText
          text: "\uf08d"
          font.family: Style.font.family
          font.pixelSize: Style.space(11)
          color: Commons.Color.accent
          opacity: 0.7
          Layout.alignment: Qt.AlignVCenter
        }

        Item { Layout.fillWidth: true }

        // ==================== HOVER TOOLBAR ====================
        Row {
          id: hoverBar
          spacing: Style.space(4)
          opacity: cardHover.hovered ? 1.0 : 0.0
          visible: true
          enabled: opacity > 0.5

          Behavior on opacity {
            NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
          }

          // 1. Snooze / Wake Button
          Rectangle {
            id: snoozeBtn
            width: Style.space(22)
            height: Style.space(22)
            radius: width / 2
            scale: snoozeMouse.pressed ? 0.92 : (snoozeMouse.containsMouse ? 1.06 : 1.0)
            Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
            color: snoozeMouse.pressed
              ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.25)
              : (snoozeMouse.containsMouse ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.15) : "transparent")

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "\uf017"
              font.family: Style.font.family
              font.pixelSize: Style.space(12)
              color: snoozeMouse.containsMouse ? Commons.Color.accent : cardRoot.dimColor
            }

            MouseArea {
              id: snoozeMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: cardRoot.tooltipRequested(snoozeBtn, cardRoot.isSnoozed ? strings.t("wakeNow") : strings.t("snooze"))
              onExited: cardRoot.tooltipHidden(snoozeBtn)
              onClicked: {
                cardRoot.tooltipHidden(snoozeBtn)
                if (cardRoot.isSnoozed) {
                  cardRoot.wakeRequested(cardRoot.notificationData ? cardRoot.notificationData.key : "")
                } else {
                  cardRoot.openSnooze(snoozeBtn, -1, -1)
                }
              }
            }
          }

          // 2. Pin Button
          Rectangle {
            id: pinBtn
            width: Style.space(22)
            height: Style.space(22)
            radius: width / 2
            scale: pinMouse.pressed ? 0.92 : (pinMouse.containsMouse ? 1.06 : 1.0)
            Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
            color: pinMouse.pressed
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)
              : (cardRoot.isPinned
                 ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                 : (pinMouse.containsMouse ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.15) : "transparent"))

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "\uf08d"
              font.family: Style.font.family
              font.pixelSize: Style.space(12)
              color: cardRoot.isPinned ? Commons.Color.accent : (pinMouse.containsMouse ? cardRoot.foreground : cardRoot.dimColor)
            }

            MouseArea {
              id: pinMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: cardRoot.tooltipRequested(pinBtn, cardRoot.isPinned ? strings.t("unpin") : strings.t("pin"))
              onExited: cardRoot.tooltipHidden(pinBtn)
              onClicked: cardRoot.pinToggled(cardRoot.notificationData ? cardRoot.notificationData.key : "")
            }
          }

          // 3. Mute App Button
          Rectangle {
            id: muteBtn
            visible: !!(cardRoot.notificationData && !Model.isSystemApp(cardRoot.notificationData.app))
            width: Style.space(22)
            height: Style.space(22)
            radius: width / 2
            scale: muteMouse.pressed ? 0.92 : (muteMouse.containsMouse ? 1.06 : 1.0)
            Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
            color: muteMouse.pressed
              ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.3)
              : (muteMouse.containsMouse ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.15) : "transparent")

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "\uf1f6"
              font.family: Style.font.family
              font.pixelSize: Style.space(12)
              color: muteMouse.containsMouse ? Commons.Color.urgent : cardRoot.dimColor
            }

            MouseArea {
              id: muteMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: cardRoot.tooltipRequested(muteBtn, strings.t("muteApp").arg(cardRoot.notificationData ? (cardRoot.notificationData.app || "") : ""))
              onExited: cardRoot.tooltipHidden(muteBtn)
              onClicked: {
                cardRoot.tooltipHidden(muteBtn)
                cardRoot.muteAppRequested(cardRoot.notificationData ? cardRoot.notificationData.app : "")
              }
            }
          }
        }

        // Close (X) Button
        Rectangle {
          id: closeBtn
          width: Style.space(22)
          height: Style.space(22)
          radius: width / 2
          scale: closeMouse.pressed ? 0.90 : (closeMouse.containsMouse ? 1.08 : 1.0)
          Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
          color: closeMouse.pressed
            ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.35)
            : (closeMouse.containsMouse ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2) : "transparent")

          Behavior on color {
            ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad }
          }

          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "\uf00d"
            font.family: Style.font.family
            font.pixelSize: Style.space(12)
            color: closeMouse.containsMouse ? Commons.Color.urgent : cardRoot.dimColor
          }

          MouseArea {
            id: closeMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: cardRoot.tooltipRequested(closeBtn, strings.t("dismiss"))
            onExited: cardRoot.tooltipHidden(closeBtn)
            onClicked: cardRoot.triggerDismiss()
          }
        }
      }

      // ==================== HEADLINE, BODY & INLINE ACTIONS ====================
      RowLayout {
        width: parent.width
        spacing: Style.space(10)

        Column {
          Layout.fillWidth: true
          Layout.alignment: Qt.AlignVCenter
          spacing: Style.space(4)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: cardRoot.notificationData ? (cardRoot.notificationData.summary || "") : ""
            font.family: Style.font.family
            font.pixelSize: Math.max(13, Style.font.body)
            font.bold: true
            color: cardRoot.foreground
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            visible: !!(cardRoot.notificationData && cardRoot.notificationData.body)
            textFormat: Text.PlainText
            text: cardRoot.notificationData ? (cardRoot.notificationData.body || "") : ""
            font.family: Style.font.family
            font.pixelSize: Math.max(12, Style.font.caption + 1)
            color: cardRoot.dimColor
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            lineHeight: 1.2
          }
        }

        // ==================== ACTIONS ROW ====================
        Row {
          id: actionsRow
          Layout.alignment: Qt.AlignVCenter
          visible: cardRoot.isSnoozed || !!(cardRoot.cardActions && cardRoot.cardActions.total > 0)
          spacing: Style.space(6)

          // Wake Now Button (Visible when snoozed)
          Rectangle {
            visible: cardRoot.isSnoozed
            height: Style.space(26)
            implicitWidth: wakeLabel.implicitWidth + Style.space(20)
            radius: Style.space(6)
            scale: wakeMouse.pressed ? 0.95 : (wakeMouse.containsMouse ? 1.02 : 1.0)
            Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

            color: wakeMouse.pressed
              ? Qt.darker(Commons.Color.accent, 1.25)
              : (wakeMouse.containsMouse ? Commons.Color.accent : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18))
            border.color: Commons.Color.accent
            border.width: 1

            Text {
              id: wakeLabel
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: strings.t("wakeNow")
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: wakeMouse.containsMouse ? Commons.Color.background : Commons.Color.accent
            }

            MouseArea {
              id: wakeMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: cardRoot.wakeRequested(cardRoot.notificationData ? cardRoot.notificationData.key : "")
            }
          }

          // Direct Action Buttons (up to 2)
          Repeater {
            model: (!cardRoot.isSnoozed && cardRoot.cardActions && cardRoot.cardActions.direct) || []

            Rectangle {
              id: actBtn
              property bool copied: false

              Timer {
                id: copyResetTimer
                interval: 1200
                repeat: false
                onTriggered: actBtn.copied = false
              }

              height: Style.space(26)
              implicitWidth: actLabel.implicitWidth + Style.space(20)
              radius: Style.space(6)
              scale: actMouse.pressed ? 0.95 : (actMouse.containsMouse ? 1.02 : 1.0)
              Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }

              color: actMouse.pressed
                ? Qt.darker(Commons.Color.accent, 1.25)
                : (actMouse.containsMouse ? Commons.Color.accent : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.15))
              border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)
              border.width: 1

              Behavior on color {
                ColorAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad }
              }

              Text {
                id: actLabel
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: (actBtn.copied || (index === 0 && cardRoot.firstButtonCopied)) ? strings.t("copied") : modelData.label
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                color: actMouse.containsMouse ? Commons.Color.background : Commons.Color.accent
              }

              MouseArea {
                id: actMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (modelData.kind === "code") {
                    cardRoot.executeCodeCopy(String(modelData.value))
                    actBtn.copied = true
                    copyResetTimer.restart()
                    cardRoot.copiedToastRequested(strings.t("copiedText"))
                  } else if (modelData.kind === "url") {
                    cardRoot.executeUrlOpen(String(modelData.value))
                  } else if (modelData.kind === "app") {
                    cardRoot.actionTriggered(cardRoot.notificationData ? cardRoot.notificationData.key : "", "default_open_app")
                  } else {
                    cardRoot.actionTriggered(cardRoot.notificationData ? cardRoot.notificationData.key : "", String(modelData.id))
                  }
                }
              }
            }
          }

          // More Actions Menu Button (if > 2 actions)
          Rectangle {
            id: moreBtn
            visible: !cardRoot.isSnoozed && !!(cardRoot.cardActions && cardRoot.cardActions.more && cardRoot.cardActions.more.length > 0)
            height: Style.space(26)
            implicitWidth: moreLabel.implicitWidth + Style.space(16)
            radius: Style.space(6)
            scale: moreMouse.pressed ? 0.95 : (moreMouse.containsMouse ? 1.02 : 1.0)
            Behavior on scale { NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutQuad } }
            color: moreMouse.pressed
              ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.22)
              : (moreMouse.containsMouse ? Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.14) : Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.08))
            border.color: cardRoot.cardBorder
            border.width: 1

            Text {
              id: moreLabel
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: strings.t("more").arg(cardRoot.cardActions && cardRoot.cardActions.more ? cardRoot.cardActions.more.length : 0)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: cardRoot.foreground
            }

            MouseArea {
              id: moreMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: cardRoot.openMore()
            }
          }
        }
      }

      // ==================== IMAGE / SCREENSHOT PREVIEW ====================
      Rectangle {
        id: previewContainer
        width: parent.width
        visible: cardRoot.resolvedPreviewImage !== "" && previewImg.status !== Image.Error
        height: visible ? Style.space(136) : 0
        radius: Style.space(8)
        clip: true
        color: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.06)
        border.color: cardRoot.cardBorder
        border.width: 1

        Image {
          id: previewImg
          anchors.fill: parent
          source: cardRoot.resolvedPreviewImage
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: false
          sourceSize: Qt.size(480, 270)
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: cardRoot.resolvedPreviewImage.indexOf("file://") === 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: function(mouse) {
            if (cardRoot.resolvedPreviewImage.indexOf("file://") === 0) {
              mouse.accepted = true
              let localPath = cardRoot.resolvedPreviewImage.slice(7)
              try { localPath = decodeURIComponent(localPath) } catch (e) {}
              Quickshell.execDetached(["xdg-open", localPath])
            } else {
              mouse.accepted = false
            }
          }
        }
      }

      // ==================== PROGRESS BAR ====================
      Column {
        width: parent.width
        visible: cardRoot.hasProgress
        spacing: Style.space(4)

        Rectangle {
          width: parent.width
          height: Style.space(4)
          radius: 2
          color: Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.12)
          clip: true

          Rectangle {
            width: parent.width * Math.min(1.0, Math.max(0.0, (cardRoot.notificationData && typeof cardRoot.notificationData.progress === "number" ? cardRoot.notificationData.progress : 0) / 100))
            height: parent.height
            radius: 2
            color: Commons.Color.accent

            Behavior on width {
              NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }
          }
        }

        RowLayout {
          width: parent.width
          Text {
            textFormat: Text.PlainText
            text: (cardRoot.notificationData && typeof cardRoot.notificationData.progress === "number" ? Math.round(cardRoot.notificationData.progress) : 0) + "%"
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
            color: Commons.Color.accent
          }
          Item { Layout.fillWidth: true }
          Text {
            textFormat: Text.PlainText
            text: (cardRoot.notificationData && cardRoot.notificationData.eta) || ""
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: cardRoot.dimColor
          }
        }
      }

      // ==================== APP GROUP COLLAPSE / EXPAND BADGE ====================
      RowLayout {
        visible: cardRoot.isGroupHeader && cardRoot.groupExtraCount > 0
        width: parent.width
        spacing: Style.space(6)

        Rectangle {
          Layout.fillWidth: true
          height: Style.space(24)
          radius: Style.space(5)
          color: groupMouse.containsMouse ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18) : Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.05)
          border.color: cardRoot.cardBorder
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: Style.space(6)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: cardRoot.groupExpanded ? "\uf106" : "\uf107"
              font.family: Style.font.family
              font.pixelSize: Style.space(12)
              color: Commons.Color.accent
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: cardRoot.groupExpanded
                ? strings.t("collapseGroup")
                : strings.t("moreFromApp").arg(cardRoot.groupExtraCount).arg(cardRoot.notificationData && cardRoot.notificationData.app ? cardRoot.notificationData.app : "")
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: cardRoot.foreground
            }
          }

          MouseArea {
            id: groupMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cardRoot.groupToggleRequested(
              cardRoot.notificationData ? cardRoot.notificationData.app : "",
              cardRoot.notificationData ? cardRoot.notificationData.sectionName : ""
            )
          }
        }

        Rectangle {
          visible: cardRoot.groupDismissableCount > 0
          height: Style.space(24)
          implicitWidth: dismissGroupTxt.implicitWidth + Style.space(14)
          radius: Style.space(5)
          color: dismissGroupMouse.containsMouse ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2) : Qt.rgba(cardRoot.foreground.r, cardRoot.foreground.g, cardRoot.foreground.b, 0.05)
          border.color: dismissGroupMouse.containsMouse ? Commons.Color.urgent : cardRoot.cardBorder
          border.width: 1

          Text {
            id: dismissGroupTxt
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("dismissAllCount").arg(cardRoot.groupDismissableCount)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
            color: dismissGroupMouse.containsMouse ? Commons.Color.urgent : cardRoot.dimColor
          }

          MouseArea {
            id: dismissGroupMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cardRoot.dismissGroupRequested(
              cardRoot.notificationData ? cardRoot.notificationData.app : "",
              cardRoot.notificationData ? cardRoot.notificationData.sectionName : ""
            )
          }
        }
      }
    }
  }
  }
}
