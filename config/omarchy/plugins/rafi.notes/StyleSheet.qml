import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "./components"
import "./lib/Glyphs.mjs" as Glyphs
import "./lib/Palette.mjs" as Palette
import "./lib/Settings.mjs" as Settings

// The settings of how notes look, with a note that shows them, and the setup
// of the command line. Nothing is saved here: a change is reported and comes
// back in cfg.
Item {
  id: sheet

  required property var store
  // The style settings, normalized.
  required property var cfg
  required property var strings
  // The board's font, which notes with none of their own take.
  property string sans: "sans-serif"

  signal settingChanged(string key, var value)
  signal resetRequested()
  signal keysRequested()

  // Keys belong to a field or a list of the sheet, not to the panel.
  readonly property bool typing: paperField.typing || inkField.typing || fontPicker.popupOpen
  onTypingChanged: if (!typing) Qt.callLater(function() { if (!sheet.typing) sheet.keysRequested() })

  // The place of the palette whose colors are being set.
  property string slot: ""
  readonly property string editedSlot: slot !== "" ? slot : (cfg.defaultColor !== "auto" ? cfg.defaultColor : Palette.SLOTS[0])
  readonly property var edited: Palette.swatch(cfg, editedSlot)
  readonly property bool changedSlot: !!(cfg.colors && cfg.colors[editedSlot])

  readonly property color ink: Commons.Color.popups.text
  readonly property color inkDim: Qt.alpha(ink, 0.6)
  readonly property bool twoColumns: width >= Style.space(560)
  readonly property real columnGap: Style.space(24)
  readonly property real columnWidth: twoColumns ? (width - columnGap) / 2 : width

  readonly property var fontOptions: [{ value: "", label: strings.t("style.font.default") }].concat(
    Qt.fontFamilies().filter(Settings.isFamily))

  implicitHeight: layout.implicitHeight

  // Changes the colors of the edited place. A null value gives that one back
  // to the preset.
  function setColors(patch) {
    var colors = {}
    for (var key in cfg.colors) colors[key] = cfg.colors[key]
    var entry = {}
    for (var name in colors[editedSlot]) entry[name] = colors[editedSlot][name]
    for (var change in patch) {
      if (patch[change] === null) delete entry[change]
      else entry[change] = patch[change]
    }
    if (Object.keys(entry).length > 0) colors[editedSlot] = entry
    else delete colors[editedSlot]
    sheet.settingChanged("colors", colors)
  }

  component Heading: PanelSectionHeader {
    foreground: Commons.Color.popups.text
  }

  component Label: Text {
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  component Swatches: Row {
    id: swatches
    property string chosen: ""
    signal picked(string key)
    spacing: Style.spacing.sm

    Repeater {
      model: Palette.SLOTS

      Rectangle {
        id: swatch
        required property string modelData
        readonly property var pair: Palette.swatch(sheet.cfg, swatch.modelData)
        readonly property bool selected: swatches.chosen === swatch.modelData
        width: Math.min(Style.space(30), (sheet.columnWidth - 7 * swatches.spacing) / 8)
        height: width
        radius: height / 2
        color: swatch.pair.paper
        border.width: swatch.selected ? Math.max(2, Style.space(2)) : Math.max(1, Style.space(1))
        border.color: Qt.alpha(sheet.ink, swatch.selected ? 1 : 0.25)

        Text {
          visible: swatch.selected
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: Glyphs.CHECK
          color: swatch.pair.ink
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: swatches.picked(swatch.modelData)
        }
        HoverHandler { id: hover }
        PanelToolTip {
          visible: hover.hovered
          text: sheet.strings.t("color." + swatch.modelData)
        }
      }
    }
  }

  Flow {
    id: layout
    width: parent.width
    spacing: sheet.columnGap

    // ------------------------------------------------- preview and colors
    Column {
      width: sheet.columnWidth
      spacing: Style.spacing.lg

      Rectangle {
        width: parent.width
        height: (sheet.cfg.markdown ? sample.implicitHeight : typed.implicitHeight) + Style.space(24)
        radius: sheet.cfg.cornerRadius >= 0 ? Math.round(Style.space(sheet.cfg.cornerRadius)) : Style.cornerRadius
        color: sheet.edited.paper
        border.width: Math.max(1, Style.space(1))
        border.color: Qt.darker(sheet.edited.paper, 1.07)

        MarkdownView {
          id: sample
          visible: sheet.cfg.markdown
          x: Style.space(12)
          y: Style.space(12)
          width: parent.width - 2 * x
          source: sheet.strings.t("style.preview")
          fontFamily: sheet.cfg.fontFamily !== "" ? sheet.cfg.fontFamily : sheet.sans
          fontSize: Math.round(Style.space(sheet.cfg.fontSize > 0 ? sheet.cfg.fontSize : 14))
          ink: sheet.edited.ink
          paper: sheet.edited.paper
        }
        Text {
          id: typed
          visible: !sheet.cfg.markdown
          x: sample.x
          y: sample.y
          width: sample.width
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          text: sample.source
          color: sheet.edited.ink
          font.family: sample.fontFamily
          font.pixelSize: sample.fontSize
        }
      }

      Heading { text: sheet.strings.t("style.colors") }

      Label { width: parent.width; text: sheet.strings.t("style.palette") }
      Flow {
        width: parent.width
        spacing: Style.spacing.sm

        Repeater {
          model: Palette.PRESET_IDS

          Button {
            required property string modelData
            bordered: true
            selected: sheet.cfg.palette === modelData
            foreground: sheet.ink
            fontSize: Style.font.bodySmall
            text: sheet.strings.t("style.palette." + modelData)
            onClicked: sheet.settingChanged("palette", modelData)
          }
        }
      }

      Label { width: parent.width; text: sheet.strings.t("style.colors.description"); color: sheet.inkDim }
      Swatches {
        chosen: sheet.editedSlot
        onPicked: function(key) { sheet.slot = key }
      }

      ColorField {
        id: paperField
        width: parent.width
        label: sheet.strings.t("style.paper")
        value: sheet.edited.paper
        onPicked: function(hex) { sheet.setColors({ paper: hex }) }
        onKeysRequested: sheet.keysRequested()
      }
      ColorField {
        id: inkField
        width: parent.width
        label: sheet.strings.t("style.ink")
        value: sheet.edited.ink
        onPicked: function(hex) { sheet.setColors({ ink: hex }) }
        onKeysRequested: sheet.keysRequested()
      }
      Flow {
        width: parent.width
        spacing: Style.spacing.sm

        Button {
          bordered: true
          selected: sheet.edited.auto
          foreground: sheet.ink
          fontSize: Style.font.bodySmall
          text: sheet.strings.t("style.inkAuto")
          tooltipText: sheet.strings.t("style.inkAuto.description")
          onClicked: sheet.setColors({ ink: "auto" })
        }
        Button {
          visible: sheet.changedSlot
          bordered: true
          foreground: sheet.ink
          fontSize: Style.font.bodySmall
          iconText: Glyphs.RESET
          text: sheet.strings.t("style.resetColor")
          onClicked: sheet.setColors({ paper: null, ink: null })
        }
      }

      Label { width: parent.width; text: sheet.strings.t("style.newNotes") }
      Button {
        bordered: true
        selected: sheet.cfg.defaultColor === "auto"
        foreground: sheet.ink
        fontSize: Style.font.bodySmall
        text: sheet.strings.t("style.newNotes.auto")
        onClicked: sheet.settingChanged("defaultColor", "auto")
      }
      Swatches {
        chosen: sheet.cfg.defaultColor
        onPicked: function(key) {
          sheet.slot = key
          sheet.settingChanged("defaultColor", key)
        }
      }
      Toggle {
        width: parent.width
        titleSize: Style.font.bodySmall
        foreground: sheet.ink
        label: sheet.strings.t("style.oneColor")
        description: sheet.strings.t("style.oneColor.description")
        checked: sheet.cfg.singleColor
        onClicked: sheet.settingChanged("singleColor", !sheet.cfg.singleColor)
      }
    }

    // --------------------------------------- text, cards and command line
    Column {
      width: sheet.columnWidth
      spacing: Style.spacing.lg

      Heading { text: sheet.strings.t("style.text") }

      SearchableDropdown {
        id: fontPicker
        width: parent.width
        label: sheet.strings.t("style.font")
        options: sheet.fontOptions
        onChanged: function(value) { sheet.settingChanged("fontFamily", value) }

        // The list sets its own value on a pick; this sets it back from cfg.
        Binding {
          target: fontPicker
          property: "value"
          value: sheet.cfg.fontFamily
        }
      }

      SliderRow {
        width: parent.width
        label: sheet.strings.t("style.size")
        // One step below the smallest size stands for the theme's own.
        minimum: 9
        maximum: 28
        value: sheet.cfg.fontSize > 0 ? sheet.cfg.fontSize : 9
        describe: function(value) {
          return value < 10 ? sheet.strings.t("style.size.default") : Commons.I18n.formatNumber(Math.round(value))
        }
        onCommitted: function(value) { sheet.settingChanged("fontSize", value < 10 ? 0 : Math.round(value)) }
      }

      Toggle {
        width: parent.width
        titleSize: Style.font.bodySmall
        foreground: sheet.ink
        label: sheet.strings.t("style.markdown")
        description: sheet.strings.t("style.markdown.description")
        checked: sheet.cfg.markdown
        onClicked: sheet.settingChanged("markdown", !sheet.cfg.markdown)
      }

      Heading { text: sheet.strings.t("style.cards") }

      SliderRow {
        width: parent.width
        label: sheet.strings.t("style.rounding")
        minimum: -1
        maximum: 24
        value: sheet.cfg.cornerRadius
        describe: function(value) {
          return value < 0 ? sheet.strings.t("style.rounding.theme") : Commons.I18n.formatNumber(Math.round(value))
        }
        onCommitted: function(value) { sheet.settingChanged("cornerRadius", Math.round(value)) }
      }

      SliderRow {
        width: parent.width
        label: sheet.strings.t("style.shadow")
        minimum: 0
        maximum: 60
        step: 2
        value: Math.round(sheet.cfg.shadow * 100)
        describe: function(value) {
          return value < 1 ? sheet.strings.t("style.shadow.none") : Commons.I18n.formatNumber(Math.round(value)) + "%"
        }
        onCommitted: function(value) { sheet.settingChanged("shadow", Math.round(value) / 100) }
      }

      SliderRow {
        width: parent.width
        label: sheet.strings.t("style.backdrop")
        minimum: 20
        maximum: 100
        step: 2
        value: Math.round(sheet.cfg.backdrop * 100)
        describe: function(value) { return Commons.I18n.formatNumber(Math.round(value)) + "%" }
        onCommitted: function(value) { sheet.settingChanged("backdrop", Math.round(value) / 100) }
      }

      Heading { text: sheet.strings.t("style.integrations") }

      Integrations {
        width: parent.width
        strings: sheet.strings
      }

      PanelSeparator {
        width: parent.width
        foreground: sheet.ink
      }

      Button {
        bordered: true
        foreground: sheet.ink
        fontSize: Style.font.bodySmall
        iconText: Glyphs.RESET
        text: sheet.strings.t("style.reset")
        onClicked: {
          sheet.slot = ""
          sheet.resetRequested()
        }
      }
    }
  }
}
