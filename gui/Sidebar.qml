import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

Rectangle {
    id: rail
    required property int titleBarInset
    required property int titleBarHeight
    signal newSession()
    signal newWindow()
    signal browse()
    signal newChat()
    signal showCommands()
    signal hideSidebar()
    color: Theme.rail
    implicitWidth: Theme.mac ? 240 : 225

    component Heading: Text {
        width: parent.width
        leftPadding: 11
        topPadding: Theme.mac ? 10 : 18
        bottomPadding: 7
        font.pixelSize: 11
        font.weight: Font.DemiBold
        font.letterSpacing: Theme.mac ? 0 : 1.2
        font.capitalization: Theme.mac ? Font.MixedCase : Font.AllUppercase
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.muted
    }

    MouseArea {
        anchors.fill: parent
        enabled: Theme.mac
        onPositionChanged: if (pressed) rail.Window.window.startSystemMove()
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 11
        anchors.rightMargin: 11
        spacing: 0
        RowLayout {
            visible: !Theme.mac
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
        RowLayout {
            visible: Theme.mac
            Layout.preferredHeight: rail.titleBarHeight
            Layout.bottomMargin: 4
            Layout.fillWidth: true
            Layout.leftMargin: rail.titleBarInset - parent.anchors.leftMargin
            spacing: 1
            ActionButton {
                symbol: "sidebar"
                hint: "Hide sidebar  ⌘/"
                onClicked: rail.hideSidebar()
            }
            Item { Layout.fillWidth: true }
            ActionButton {
                symbol: "chat"
                enabled: Workspace.online
                hint: "New ACP chat  ⇧⌘A"
                onClicked: rail.newChat()
            }
            ActionButton {
                symbol: "folder"
                enabled: Workspace.online
                hint: "Browse files  ⇧⌘E"
                onClicked: rail.browse()
            }
            ActionButton {
                symbol: "command"
                hint: "Command palette  ⇧⌘P"
                onClicked: rail.showCommands()
            }
            ActionButton {
                symbol: "plus"
                enabled: Workspace.online
                hint: "New window  ⌘T"
                onClicked: rail.newWindow()
            }
        }
        RowLayout {
            visible: Theme.mac
            Layout.leftMargin: 9
            Layout.preferredHeight: 25
            spacing: 9
            Icon { symbol: "computer" }
            Text {
                text: Workspace.online ? "This Mac" : "Reconnecting…"
                color: Workspace.online ? Theme.ink : Theme.amber
                font.pixelSize: 12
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
                            height: Theme.mac ? 29 : 36
                            padding: Theme.mac ? 7 : 10
                            focusPolicy: Qt.NoFocus
                            hoverEnabled: true
                            onClicked: Workspace.selectBox(group.modelData.id)
                            background: Rectangle {
                                radius: Theme.mac ? height / 2 : 6
                                color: group.modelData.selected ? Theme.selected
                                     : entry.hovered ? Theme.hover : "transparent"
                            }
                            contentItem: RowLayout {
                                spacing: 9
                                Icon {
                                    visible: !Theme.mac
                                    symbol: "window"
                                    ink: group.modelData.selected ? Theme.mint : Theme.muted
                                }
                                Rectangle {
                                    visible: Theme.mac
                                    implicitWidth: 19
                                    implicitHeight: 17
                                    radius: 5
                                    color: ["#497eb6","#9465bc","#c46d42","#449574","#6068b6"][group.modelData.id % 5]
                                    Icon {
                                        anchors.centerIn: parent
                                        width: 13; height: 13
                                        ink: "white"
                                    symbol: group.modelData.kind === "files" ? "folder" :
                                            group.modelData.kind === "acp" ? "chat" :
                                                group.modelData.kind === "preview" ? "file" : "terminal"
                                    }
                                    Rectangle {
                                        visible: group.modelData.status !== "idle"
                                        x: 13; y: -2; width: 8; height: 8; radius: 4
                                        color: Theme.statusColor(group.modelData.status)
                                        border.color: Theme.rail
                                    }
                                }
                                Text {
                                    Layout.fillWidth: !Theme.mac
                                    Layout.maximumWidth: Theme.mac ? 132 : 165
                                    text: group.modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.pixelSize: 13
                                    color: Theme.ink
                                }
                                Text {
                                    visible: Theme.mac
                                    Layout.fillWidth: true
                                    text: group.modelData.cwd
                                    textFormat: Text.PlainText
                                    color: Theme.muted
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                                Text {
                                    visible: !Theme.mac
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
            visible: !Theme.mac
            symbol: "plus"
            text: "New session"
            hint: "Ctrl+Shift+N"
            enabled: Workspace.online
            onClicked: rail.newSession()
            Layout.bottomMargin: 10
        }
        Rectangle { visible: !Theme.mac; Layout.fillWidth: true; height: 1; color: Theme.line }
        RowLayout {
            Layout.preferredHeight: 46
            Layout.leftMargin: 12
            spacing: 9
            Rectangle {
                visible: !Theme.mac
                width: 7; height: 7; radius: 4
                color: Workspace.online ? Theme.mint : Theme.amber
            }
            Text {
                text: Theme.mac ? "Manyworlds" : Workspace.online ? "Local server" : "Reconnecting…"
                color: Theme.muted
                font.pixelSize: 12
            }
            Item { visible: Theme.mac; Layout.fillWidth: true }
            ActionButton {
                visible: Theme.mac
                compact: true
                symbol: "plus"
                hint: "New session  ⌘N"
                enabled: Workspace.online
                onClicked: rail.newSession()
            }
        }
    }
}
