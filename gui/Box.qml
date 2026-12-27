import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

FocusScope {
    id: box
    required property int boxId
    required property var info
    required property bool canZoom
    required property bool zoomed
    signal splitRequested(string direction)
    signal zoomRequested()
    readonly property bool fileBox: info.kind === "files" || info.kind === "preview"
    readonly property bool chatBox: info.kind === "acp"
    readonly property bool selected: Theme.mac ? focus : activeFocus
    readonly property int token: chatBox ? 0 : info.token || 0
    readonly property color statusInk: Theme.statusColor(info.status)
    clip: true

    function activate() {
        if (chatBox && content.item) content.item.activate()
        else if (token) answer.forceActiveFocus()
        else content.forceActiveFocus()
    }
    function submit() {
        if (token)
            Workspace.send({op: "answer", id: boxId, token: token, text: answer.text})
    }
    onTokenChanged: {
        answer.clear()
        if (!token && box.activeFocus) content.forceActiveFocus()
    }

    Rectangle {
        anchors.fill: parent
        visible: Theme.mac
        color: Theme.base
        border.color: box.selected ? "#292e34" : "#191d22"
        radius: 9
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.mac ? 1 : 0
        anchors.bottomMargin: Theme.mac ? 7 : 0
        spacing: 0
        Rectangle {
            id: header
            Layout.fillWidth: true
            implicitHeight: Theme.mac ? 30 : 36
            color: Theme.mac ? "transparent" : box.activeFocus ? Theme.surface : Theme.rail
            HoverHandler { id: hover }
            MouseArea {
                anchors.fill: parent
                onPressed: content.forceActiveFocus()
                onDoubleClicked: box.zoomRequested()
                onPositionChanged: if (pressed && Theme.mac) box.Window.window.startSystemMove()
            }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 4
                spacing: Theme.mac ? 3 : 5
                Icon {
                    symbol: box.chatBox ? "chat" : box.fileBox ? (box.info.kind === "files" ? "folder" : "file") : "terminal"
                    ink: box.selected ? (Theme.mac ? Theme.ink : Theme.mint) : Theme.muted
                    implicitWidth: Theme.mac ? 15 : 18
                    implicitHeight: implicitWidth
                }
                Text {
                    Layout.maximumWidth: Math.max(45, header.width - 180)
                    text: box.info.name
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.mac && !box.selected ? "#b7bbc1" : Theme.ink
                    font.pixelSize: Theme.mac ? 12 : 13
                    font.weight: Font.DemiBold
                }
                Text {
                    Layout.fillWidth: true
                    text: Theme.mac ? Workspace.displayPath(box.info.cwd) : ""
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    font.pixelSize: 12
                    color: Theme.muted
                }
                Rectangle {
                    visible: !box.fileBox && (!Theme.mac || box.info.status !== "idle")
                    width: 6; height: 6; radius: 3; color: box.statusInk
                }
                Text {
                    visible: !Theme.mac && header.width > 330
                    text: box.fileBox ? "read only" : box.info.status
                    color: box.statusInk
                    font.pixelSize: 12
                }
                Row {
                    visible: header.width > 265 && (box.selected || hover.hovered)
                    ActionButton {
                        symbol: "split"
                        compact: true
                        hint: Theme.mac ? "Split right  ⌘D" : "Split right  Ctrl+Shift+D"
                        onClicked: box.splitRequested("right")
                    }
                    ActionButton {
                        symbol: "downSplit"
                        compact: true
                        hint: Theme.mac ? "Split down  ⇧⌘D" : "Split down  Ctrl+Shift+S"
                        onClicked: box.splitRequested("down")
                    }
                    ActionButton {
                        visible: Theme.mac && header.width > 340
                        symbol: "folder"
                        compact: true
                        hint: "Browse files here  ⇧⌘E"
                        onClicked: Workspace.browse(box.info.cwd)
                    }
                }
                ActionButton {
                    visible: box.canZoom && (box.selected || hover.hovered)
                    symbol: box.zoomed ? "restore" : "zoom"
                    compact: true
                    hint: box.zoomed ? "Restore layout" : "Zoom box"
                    onClicked: box.zoomRequested()
                }
                ActionButton {
                    visible: !Theme.mac || box.selected || hover.hovered
                    compact: true
                    symbol: "close"
                    hint: box.fileBox ? "Close box" : "Close box and stop its process"
                    onClicked: Workspace.send({op: "close", id: box.boxId})
                }
            }
            Rectangle {
                visible: !Theme.mac
                width: parent.width
                height: 1
                anchors.bottom: parent.bottom
                color: box.activeFocus ? Theme.mint : Theme.line
            }
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: prompt.implicitHeight + 20
            visible: !box.chatBox && (box.info.message !== "" || box.token !== 0)
            color: box.info.status === "waiting" ? "#302c2a" : Theme.rail
            ColumnLayout {
                id: prompt
                anchors.fill: parent
                anchors.margins: 10
                spacing: 9
                Flickable {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(message.implicitHeight, 120)
                    contentHeight: message.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    ScrollBar.vertical: ScrollBar {}
                    TextEdit {
                        id: message
                        width: parent.width - 8
                        text: box.info.message
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        color: box.statusInk
                        font.pixelSize: 13
                        readOnly: true
                        selectByMouse: true
                        onTextChanged: parent.contentY = 0
                    }
                }
                RowLayout {
                    visible: box.token !== 0
                    TextField {
                        id: answer
                        Layout.fillWidth: true
                        Layout.minimumWidth: 40
                        placeholderText: "Reply to agent"
                        selectByMouse: true
                        onAccepted: box.submit()
                        Keys.onEscapePressed: content.forceActiveFocus()
                        background: Rectangle {
                            radius: 5
                            color: Theme.base
                            border.color: answer.activeFocus ? Theme.mint : Theme.line
                        }
                    }
                    ActionButton {
                        symbol: "reply"
                        text: "Send"
                        primary: true
                        onClicked: box.submit()
                    }
                }
            }
        }
        Loader {
            id: content
            Layout.fillWidth: true
            Layout.fillHeight: true
            focus: true
            sourceComponent: box.chatBox ? chat : box.fileBox ? files : shell
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: Theme.mac && !box.selected && !hover.hovered && !box.info.token
        color: "#34000000"
        radius: 9
    }
    Component {
        id: chat
        ChatBox {
            boxId: box.boxId
            info: box.info
            focus: true
        }
    }
    Component {
        id: files
        FileBox {
            boxId: box.boxId
            path: box.info.path
            ownerId: box.info.source || 0
            browser: box.info.kind === "files"
            focus: true
        }
    }
    Component {
        id: shell
        Terminal {
            id: terminal
            focus: true
            live: box.info.running
            Component.onCompleted: attach(box.boxId)
            onCommand: request => Workspace.send(request)
            onPasteRequested: pasteDialog.open()

            Rectangle {
                visible: terminal.live && !terminal.notice && width > 0
                x: terminal.caret.x
                y: terminal.caret.y
                width: terminal.caret.width
                height: terminal.caret.height
                readonly property bool outline: !terminal.activeFocus || terminal.hollow
                color: outline ? "transparent" : Theme.mint
                opacity: outline || width <= 2 || height <= 2 ? 1 : 0.6
                border.width: outline ? 1 : 0
                border.color: Theme.mint
            }
            Rectangle {
                anchors.fill: parent
                visible: terminal.notice !== ""
                color: Theme.base
                Text {
                    anchors.centerIn: parent
                    text: terminal.notice
                    textFormat: Text.PlainText
                    color: Theme.muted
                }
            }
        }
    }
    Dialog {
        id: pasteDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: 390
        title: "Paste into terminal?"
        modal: true
        focus: true
        standardButtons: Dialog.Yes | Dialog.No
        contentItem: Label { text: "Text contains control characters or newlines." }
        onAccepted: content.item.confirmPaste(true)
        onRejected: if (content.item) content.item.confirmPaste(false)
    }
}
