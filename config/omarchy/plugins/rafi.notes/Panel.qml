import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "./components"

// The board over the whole of the bar's screen: the desktop dimmed and
// blurred behind it, the notes in the middle, and the keys that drive them.
// The service owns the plugin's IPC target, so this manages none.
//
// The shell's own panels hang from their bar icon, which is no shape for a
// board of notes, so this makes its own window. It keeps to what those do:
// one popup open at a time, Escape and a click outside close it, and the
// keyboard is taken the same way.
Panel {
  id: root
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var store: null
  property var cfg: ({})

  // The board is built the first time the panel opens, not at shell startup
  // on every monitor, and kept from then on.
  property bool built: false
  // The keyboard has been taken and may be shared again.
  property bool primed: false

  signal settingChanged(string key, var value)
  signal resetRequested()

  readonly property var board: loader.item
  readonly property var owner: hostWidget || root

  onOpenedChanged: {
    primed = false
    if (opened) {
      built = true
      primer.restart()
      Qt.callLater(function() { if (root.opened) keys.forceActiveFocus() })
      if (bar && typeof bar.requestPopout === "function") bar.requestPopout(owner)
    } else {
      primer.stop()
      if (bar && bar.activePopout === owner && typeof bar.releasePopout === "function") bar.releasePopout(owner)
    }
  }

  function switchPanel(direction) {
    if (bar && typeof bar.switchPanelFrom === "function") {
      return bar.switchPanelFrom(owner, direction)
    }
    return false
  }

  // The keyboard is taken exclusively for a moment and then only when asked,
  // as the shell's panels do: taking it that way works however the last
  // window held it, and letting go keeps clicks reaching other screens.
  Timer {
    id: primer
    interval: 75
    onTriggered: if (root.opened) root.primed = true
  }

  PanelWindow {
    id: window
    screen: root.anchorItem && root.anchorItem.QsWindow.window ? root.anchorItem.QsWindow.window.screen : null
    visible: root.opened || scene.opacity > 0
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    // The namespace of the shell's panels, whose rules leave the animation of
    // opening to the panel itself.
    WlrLayershell.namespace: "omarchy-keyboard-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: !root.opened ? WlrKeyboardFocus.None
      : (root.primed ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive)
    // Blurred where the compositor offers it, and merely dimmed where not. A
    // solid background hides the desktop, so no blur is asked for then: it is
    // the costliest thing here for an old graphics chip.
    BackgroundEffect.blurRegion: root.opened && root.cfg.backdrop < 1 ? everywhere : null

    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }

    // While it fades out, clicks already go to what is behind.
    mask: Region { item: root.opened ? scene : null }

    Region {
      id: everywhere
      width: window.width
      height: window.height
    }

    Item {
      id: scene
      anchors.fill: parent
      opacity: root.opened ? 1 : 0
      Behavior on opacity {
        NumberAnimation {
          duration: Style.duration(root.opened ? 180 : 120)
          easing.type: Easing.OutCubic
        }
      }
      LayoutMirroring.enabled: Commons.I18n.rightToLeft
      LayoutMirroring.childrenInherit: true

      Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Commons.Color.popups.background, root.cfg.backdrop)

        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
          onClicked: if (root.board) root.board.dismiss()
        }
      }

      BoardKeys {
        id: keys
        anchors.fill: parent
        board: root.board
        onLeave: root.close()
        onTabRequested: function(direction) { root.switchPanel(direction) }

        Loader {
          id: loader
          active: root.built && !!root.store
          anchors.horizontalCenter: parent.horizontalCenter
          y: Math.round(Math.max(Style.space(48), parent.height * 0.08))
          width: Math.min(parent.width - 2 * Style.space(32), Style.space(1180))
          height: parent.height - y - Style.space(24)
          scale: root.opened ? 1 : 0.97
          Behavior on scale {
            NumberAnimation {
              duration: Style.duration(180)
              easing.type: Easing.Bezier
              easing.bezierCurve: Style.easeOut
            }
          }
          sourceComponent: Board {
            store: root.store
            cfg: root.cfg
            active: root.opened
            onSettingChanged: function(key, value) { root.settingChanged(key, value) }
            onResetRequested: root.resetRequested()
            onCloseRequested: root.close()
            onKeysRequested: if (root.opened) keys.forceActiveFocus()
          }
        }
      }
    }
  }

  // A window covers one screen. Each of the others gets a clear one whose
  // only job is to close the board when it is clicked.
  Variants {
    model: root.opened ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData

        screen: modelData
        visible: root.opened && !!window.screen && modelData.name !== window.screen.name
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "omarchy-keyboard-panel-dismiss"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors {
          top: true
          bottom: true
          left: true
          right: true
        }

        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
          onPressed: root.close()
        }
      }
    }
  }
}
