import QtQuick
import qs.Commons
import "../lib/Blocks.mjs" as Blocks
import "../lib/Glyphs.mjs" as Glyphs
import "../lib/Markdown.mjs" as Markdown

// A note rendered from its Markdown. List items with their checkboxes, code
// blocks, quotes and rules are drawn here; the text between them is rendered by Qt.
//
// The text handed to Qt is never the note as typed: it is what sanitize()
// left of it. A note could hold raw HTML or an image beside its Markdown, and
// the engine would act on both: an <img> is loaded, from disk or the network.
// sanitize() leaves every Markdown meaning in place and takes out what a
// renderer could act on beyond text.
//
// Nothing here loads anything or takes the pointer: the caller asks linkAt()
// and taskAt() what a click fell on, and decides what to do about it.
Item {
  id: root

  // The note as it was typed.
  property string source: ""
  property string fontFamily: "sans-serif"
  property int fontSize: 14
  property color ink: "#000000"
  property color paper: "#ffffff"

  // Set once every property has its value: a note is laid out once, not again
  // for each property as it arrives.
  property bool ready: false
  readonly property var blocks: ready ? Blocks.split(source) : []

  Component.onCompleted: ready = true

  // Not zero while the view waits for its width: see NoteCard.textWidth.
  readonly property real textWidth: width > 0 ? width : 320
  implicitHeight: column.implicitHeight

  // The link at a point of the view, or "".
  function linkAt(x, y) {
    for (var i = 0; i < pieces.count; i++) {
      var piece = pieces.itemAt(i)
      var text = piece ? piece.text : null
      if (!text) continue
      var point = text.mapFromItem(root, x, y)
      var link = text.linkAt(point.x, point.y)
      if (link !== "") return link
    }
    return ""
  }

  // The source line of the checkbox at a point of the view, or -1.
  function taskAt(x, y) {
    var reach = Style.space(4)
    for (var i = 0; i < pieces.count; i++) {
      var piece = pieces.itemAt(i)
      var box = piece ? piece.box : null
      if (!box) continue
      var point = box.mapFromItem(root, x, y)
      if (point.x >= -reach && point.y >= -reach && point.x <= box.width + reach && point.y <= box.height + reach) {
        return piece.modelData.line
      }
    }
    return -1
  }

  // Reads Markdown into the rich text a Text shows, which is where its links,
  // code and headings can be put right (see restyle).
  function rich(markdown) {
    converter.text = ""
    converter.textFormat = TextEdit.MarkdownText
    converter.text = Markdown.sanitize(markdown)
    converter.textFormat = TextEdit.RichText
    return Markdown.restyle(converter.text, String(root.ink), String(Qt.alpha(root.ink, 0.08)))
  }

  TextEdit {
    id: converter
    visible: false
  }

  // Markdown of a block, as plain text when Markdown would find nothing in it.
  component Prose: Text {
    id: prose
    property string markdown: ""
    // A heading or a table cannot be told from plain text by isPlain.
    property bool inline: false
    property bool made: false

    function render() {
      if (prose.inline && Blocks.isPlain(prose.markdown)) {
        prose.textFormat = Text.PlainText
        prose.text = prose.markdown
      } else {
        prose.textFormat = Text.RichText
        prose.text = root.rich(prose.markdown)
      }
    }

    Component.onCompleted: {
      made = true
      render()
    }
    onMarkdownChanged: if (made) render()
    Connections {
      target: root
      function onInkChanged() { prose.render() }
    }

    color: root.ink
    font.family: root.fontFamily
    font.pixelSize: root.fontSize
    wrapMode: Text.Wrap
    lineHeight: 1.18
  }

  Column {
    id: column
    width: root.textWidth

    Repeater {
      id: pieces
      model: root.blocks

      Item {
        id: piece
        required property var modelData
        required property int index

        // Items of a list sit close; other blocks have air between them.
        readonly property real gap: index === 0 ? 0
          : modelData.type === "item" && root.blocks[index - 1] && root.blocks[index - 1].type === "item"
            ? Style.space(2) : Style.space(8)
        // What linkAt and taskAt look at.
        readonly property Item text: loader.item ? loader.item.text : null
        readonly property Item box: loader.item ? loader.item.box : null

        width: column.width
        height: gap + (loader.item ? loader.item.implicitHeight : 0)

        Loader {
          id: loader
          y: piece.gap
          width: parent.width
          sourceComponent: piece.modelData.type === "item" ? listItem
            : piece.modelData.type === "code" ? code
              : piece.modelData.type === "quote" ? quote
                : piece.modelData.type === "rule" ? rule : paragraph
        }

        Component {
          id: paragraph
          Item {
            readonly property Item text: body
            readonly property Item box: null
            implicitHeight: body.implicitHeight
            Prose {
              id: body
              width: parent.width
              markdown: piece.modelData.text
            }
          }
        }

        Component {
          id: listItem
          Item {
            id: row
            readonly property Item text: body
            readonly property Item box: piece.modelData.checked === null ? null : check
            readonly property real inset: piece.modelData.depth * root.fontSize * 1.5
            readonly property real lead: Math.round(root.fontSize * 1.7)
            // The height of one line, to center the box or bullet on.
            readonly property real line: metrics.height * 1.18
            implicitHeight: Math.max(body.implicitHeight, line)

            FontMetrics {
              id: metrics
              font.family: root.fontFamily
              font.pixelSize: root.fontSize
            }

            Rectangle {
              id: check
              visible: piece.modelData.checked !== null
              x: row.inset
              y: Math.round((metrics.height - height) / 2)
              width: Math.round(root.fontSize * 1.1)
              height: width
              radius: Math.round(width * 0.28)
              color: piece.modelData.checked === true ? Qt.alpha(root.ink, 0.78) : "transparent"
              border.width: piece.modelData.checked === true ? 0 : Math.max(1, Math.round(root.fontSize / 10))
              border.color: Qt.alpha(root.ink, 0.45)

              Text {
                visible: piece.modelData.checked === true
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: Glyphs.CHECK
                color: root.paper
                font.family: Style.font.family
                font.pixelSize: Math.round(parent.width * 0.86)
              }
            }

            Text {
              visible: piece.modelData.checked === null
              x: row.inset
              textFormat: Text.PlainText
              text: piece.modelData.marker !== "" ? piece.modelData.marker : "•"
              color: Qt.alpha(root.ink, 0.6)
              font.family: root.fontFamily
              font.pixelSize: root.fontSize
              lineHeight: 1.18
            }

            Prose {
              id: body
              x: row.inset + row.lead
              width: Math.max(Style.space(60), parent.width - x)
              inline: true
              markdown: piece.modelData.text
              opacity: piece.modelData.checked === true ? 0.5 : 1
            }
          }
        }

        Component {
          id: code
          Rectangle {
            readonly property Item text: null
            readonly property Item box: null
            implicitHeight: listing.implicitHeight + 2 * Style.space(8)
            radius: Style.space(8)
            color: Qt.alpha(root.ink, 0.07)

            Text {
              id: listing
              x: Style.space(10)
              y: Style.space(8)
              width: parent.width - 2 * x
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              text: piece.modelData.text
              color: root.ink
              font.family: "monospace"
              font.pixelSize: Math.round(root.fontSize * 0.9)
              lineHeight: 1.15
            }
          }
        }

        Component {
          id: rule
          Item {
            readonly property Item text: null
            readonly property Item box: null
            implicitHeight: Style.space(9)

            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width
              height: Math.max(1, Style.space(1))
              color: Qt.alpha(root.ink, 0.16)
            }
          }
        }

        Component {
          id: quote
          Item {
            readonly property Item text: body
            readonly property Item box: null
            implicitHeight: body.implicitHeight

            Rectangle {
              width: Style.space(3)
              height: parent.height
              radius: width / 2
              color: Qt.alpha(root.ink, 0.25)
            }
            Prose {
              id: body
              x: Style.space(12)
              width: parent.width - x
              markdown: piece.modelData.text
              opacity: 0.72
            }
          }
        }
      }
    }
  }
}
