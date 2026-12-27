import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

Rectangle {
    id: block
    required property string source
    required property string language
    property string title: language || "Code"
    property string summary: ""
    property bool truncated: false
    implicitHeight: body.height + 14
    color: Theme.rail
    border.color: Theme.line
    radius: 7

    Column {
        id: body
        x: 10; y: 7
        width: parent.width - 20
        spacing: 6
        RowLayout {
            width: parent.width
            Text {
                Layout.fillWidth: true
                text: block.title
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: Theme.muted
                font.pixelSize: 12
                font.weight: Font.DemiBold
                HoverHandler { id: hover }
                ToolTip.visible: truncated && hover.hovered
                ToolTip.text: block.title
            }
            Text {
                visible: block.summary !== ""
                text: block.summary
                textFormat: Text.PlainText
                color: Theme.ink
                font.pixelSize: 12
            }
            ActionButton {
                compact: true
                visible: block.source.length > 0
                symbol: "copy"
                text: block.width > 280 ? (confirmation.running ? "Copied" : "Copy") : ""
                hint: "Copy " + block.title
                onClicked: {
                    ChatFormat.copy(block.source)
                    confirmation.restart()
                }
                Timer { id: confirmation; interval: 1400 }
            }
        }
        TextEdit {
            width: parent.width
            visible: block.source.length > 0
            text: block.source.replace(/\r?\n$/, "")
            textFormat: TextEdit.PlainText
            color: Theme.ink
            font.family: Theme.mac ? "Menlo" : "monospace"
            font.pixelSize: 13
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.WrapAnywhere
            Component.onCompleted: ChatFormat.highlight(textDocument, block.language)
        }
        Text {
            width: parent.width
            visible: block.truncated
            text: block.source ? "Diff truncated" : "Diff exceeds preview limits"
            wrapMode: Text.Wrap
            color: Theme.amber
        }
    }
}
