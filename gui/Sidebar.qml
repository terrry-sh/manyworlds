import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

Rectangle {
    id: rail
    signal newSession()
    color: Theme.rail
    implicitWidth: 225

    component Heading: Text {
        width: parent.width
        leftPadding: 11
        topPadding: 18
        bottomPadding: 7
        font.pixelSize: 11
        font.weight: Font.DemiBold
        font.letterSpacing: 1.2
        font.capitalization: Font.AllUppercase
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.muted
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 11
        anchors.rightMargin: 11
        spacing: 0
        RowLayout {
            Layout.preferredHeight: 56
            Layout.leftMargin: 8
            spacing: 9
            Icon {
                symbol: "worlds"
                ink: Theme.mint
                implicitWidth: 26
                implicitHeight: 26
            }
            Text {
                text: "Manyworlds"
                color: Theme.ink
                font.pixelSize: 17
                font.weight: Font.DemiBold
            }
        }
        Flickable {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: entries.height
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}

            Column {
                id: entries
                width: parent.width
                spacing: 2
                Heading {
                    visible: Workspace.attention.length > 0
                    text: "Needs attention"
                    color: Theme.amber
                }
                Repeater {
                    model: Workspace.attention
                    delegate: ItemDelegate {
                        id: task
                        required property var modelData
                        width: entries.width
                        focusPolicy: Qt.NoFocus
                        hoverEnabled: true
                        padding: 10
                        onClicked: Workspace.selectBox(modelData.id)
                        background: Rectangle {
                            radius: 6
                            color: task.hovered ? "#463b32" : "#302c2a"
                        }
                        contentItem: Column {
                            spacing: 4
                            Text {
                                width: parent.width
                                text: task.modelData.name + "  ·  " + task.modelData.window
                                color: Theme.amber
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                text: task.modelData.message || "Waiting"
                                font.pixelSize: 12
                                color: Theme.ink
                                textFormat: Text.PlainText
                                maximumLineCount: 2
                                wrapMode: Text.Wrap
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
                Repeater {
                    model: Workspace.windows
                    delegate: Column {
                        id: group
                        required property var modelData
                        width: entries.width
                        Heading {
                            visible: group.modelData.firstInSession
                            text: group.modelData.session
                        }
                        ItemDelegate {
                            id: entry
                            width: parent.width
                            height: 36
                            padding: 10
                            focusPolicy: Qt.NoFocus
                            hoverEnabled: true
                            onClicked: Workspace.selectBox(group.modelData.id)
                            background: Rectangle {
                                radius: 6
                                color: group.modelData.selected ? Theme.selected
                                     : entry.hovered ? Theme.hover : "transparent"
                            }
                            contentItem: RowLayout {
                                spacing: 9
                                Icon {
                                    symbol: "window"
                                    ink: group.modelData.selected ? Theme.mint : Theme.muted
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: group.modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.pixelSize: 13
                                    color: Theme.ink
                                }
                                Text {
                                    text: group.modelData.count
                                    font.pixelSize: 12
                                    color: group.modelData.selected ? Theme.mint : Theme.muted
                                }
                            }
                        }
                    }
                }
            }
        }
        ActionButton {
            symbol: "plus"
            text: "New session"
            hint: "Ctrl+Shift+N"
            enabled: Workspace.online
            onClicked: rail.newSession()
            Layout.bottomMargin: 10
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
        RowLayout {
            Layout.preferredHeight: 46
            Layout.leftMargin: 12
            spacing: 9
            Rectangle {
                width: 7; height: 7; radius: 4
                color: Workspace.online ? Theme.mint : Theme.amber
            }
            Text {
                text: Workspace.online ? "Local server" : "Reconnecting…"
                color: Theme.muted
                font.pixelSize: 12
            }
        }
    }
}
