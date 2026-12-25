import QtQuick
import QtQuick.Controls
import Manyworlds 1.0

Popup {
    id: palette
    required property var actions
    parent: Overlay.overlay
    width: Math.min(parent.width - 48, 500)
    x: Math.round((parent.width - width) / 2)
    y: Math.round(parent.height * 0.15)
    padding: 8
    focus: true
    modal: true
    background: Rectangle {
        color: Theme.surface
        border.color: Theme.line
        radius: 12
    }
    onOpened: {
        query.clear()
        results.currentIndex = 0
        query.forceActiveFocus()
    }

    function choose(index) {
        const entry = results.model[index]
        if (!entry) return
        close()
        if (entry.id) Workspace.selectBox(entry.id)
        else entry.trigger()
    }

    contentItem: Column {
        spacing: 6
        TextField {
            id: query
            width: parent.width
            placeholderText: "Search commands and windows"
            font.pixelSize: 15
            padding: 10
            background: Rectangle { color: Theme.base; radius: 6 }
            onTextChanged: results.currentIndex = 0
            Keys.onDownPressed: results.incrementCurrentIndex()
            Keys.onUpPressed: results.decrementCurrentIndex()
            onAccepted: palette.choose(results.currentIndex)
        }
        ListView {
            id: results
            width: parent.width
            height: Math.min(contentHeight, palette.parent.height * 0.65, 340)
            clip: true
            keyNavigationWraps: true
            highlightMoveDuration: 0
            model: {
                const term = query.text.trim().toLowerCase()
                const windows = Workspace.windows.map(w => ({ id: w.id, text: w.session + "  /  " + w.name }))
                return palette.actions.filter(a => a.enabled).concat(windows)
                              .filter(a => a.text.toLowerCase().includes(term))
            }
            delegate: ItemDelegate {
                id: row
                required property var modelData
                required property int index
                width: results.width
                height: 34
                hoverEnabled: true
                onClicked: palette.choose(index)
                background: Rectangle {
                    radius: 6
                    color: row.ListView.isCurrentItem ? Theme.selected : row.hovered ? Theme.hover : "transparent"
                }
                contentItem: Text {
                    color: Theme.ink
                    text: row.modelData.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.muted
                        text: {
                            const key = String(row.modelData.shortcut || "")
                            return Theme.mac ? key.replace("Ctrl+Shift+", "⇧⌘").replace("Ctrl+", "⌘")
                                                  .replace("Return", "↩") : key
                        }
                    }
                }
            }
        }
        Label {
            visible: results.count === 0
            text: "No matching commands or windows"
            color: Theme.muted
            padding: 10
        }
    }
}
