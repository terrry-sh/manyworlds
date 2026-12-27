import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

Rectangle {
    id: card
    required property var entry
    signal toggle()
    readonly property bool expandable: !!(entry.input || entry.output || entry.result || entry.diffs.count)
    readonly property color statusColor: entry.status === "completed" ? Theme.mint :
        entry.status === "failed" ? Theme.red : entry.status === "pending" ? Theme.amber :
        entry.status === "in_progress" ? "#94baff" : Theme.muted
    implicitHeight: header.height + (details.active ? details.height + 10 : 0)
    color: Theme.surface
    border.color: header.hovered && expandable ? Theme.muted : Theme.line
    radius: 8
    AbstractButton {
        id: header
        width: parent.width
        height: Math.max(38, summary.implicitHeight + 14)
        hoverEnabled: true
        enabled: card.expandable
        Accessible.name: card.entry.text + " · " + status.text
        onClicked: card.toggle()
        contentItem: RowLayout {
            id: summary
            spacing: 7
            Item { implicitWidth: 4 }
            Text {
                visible: card.expandable
                text: card.entry.expanded ? "▾" : "▸"
                color: Theme.muted
            }
            Text {
                visible: card.width > 350
                text: card.entry.kind || "Tool"
                textFormat: Text.PlainText
                color: Theme.muted
                font.capitalization: Font.Capitalize
                font.pixelSize: 12
            }
            Text {
                Layout.fillWidth: true
                text: card.entry.text
                textFormat: Text.PlainText
                font.pixelSize: 13
                font.weight: Font.Medium
                color: Theme.ink
                wrapMode: Text.Wrap
                maximumLineCount: card.entry.expanded ? 100 : 1
                elide: Text.ElideRight
            }
            Rectangle { width: 6; height: 6; radius: 3; color: card.statusColor }
            Text {
                id: status
                text: (card.entry.status || "pending").replace(/_/g, " ")
                textFormat: Text.PlainText
                color: card.statusColor
                font.pixelSize: 12
            }
            Item { implicitWidth: 4 }
        }
    }
    Loader {
        id: details
        x: 10; y: header.height
        width: parent.width - 20
        active: card.expandable && card.entry.expanded
        sourceComponent: Column {
            spacing: 7
            Repeater {
                model: card.entry.diffs
                delegate: ChatCode {
                    required property string path
                    required property string patch
                    required property int added
                    required property int removed
                    required property bool created
                    required property var model
                    width: details.width
                    title: (created ? "New file  ·  " : "") + Workspace.displayPath(path)
                    language: "diff"
                    source: patch
                    truncated: model.truncated
                    summary: !patch ? (truncated ? "" : "No changes") : "+" + added + "  −" + removed
                }
            }
            ChatCode {
                width: details.width
                visible: source !== ""
                title: "Input"
                language: "json"
                source: card.entry.input
            }
            ChatCode {
                width: details.width
                visible: source !== ""
                title: "Output"
                language: "text"
                source: card.entry.result || card.entry.output
            }
            ChatCode {
                width: details.width
                visible: !!card.entry.result && source !== "" && source !== card.entry.result
                title: "Raw output"
                language: "json"
                source: card.entry.output
            }
        }
    }
}
