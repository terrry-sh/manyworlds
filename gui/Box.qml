import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

FocusScope {
    id: box
    required property int boxId
    required property var info
    readonly property int token: info.token || 0
    readonly property color statusInk: Theme.statusColor(info.status)
    clip: true

    function activate() {
        if (token) answer.forceActiveFocus()
        else terminal.forceActiveFocus()
    }
    function submit() {
        if (token)
            Workspace.send({op: "answer", id: boxId, token: token, text: answer.text})
    }
    onTokenChanged: {
        answer.clear()
        if (!token && box.activeFocus) terminal.forceActiveFocus()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 36
            color: box.activeFocus ? Theme.surface : Theme.rail
            TapHandler { onTapped: terminal.forceActiveFocus() }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 4
                spacing: 7
                Icon {
                    symbol: "terminal"
                    ink: box.activeFocus ? Theme.mint : Theme.muted
                }
                Text {
                    Layout.fillWidth: true
                    text: box.info.name
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.ink
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Rectangle { width: 6; height: 6; radius: 3; color: box.statusInk }
                Text { text: box.info.status; color: box.statusInk; font.pixelSize: 12 }
                ActionButton {
                    symbol: "close"
                    hint: "Close box and stop its process"
                    onClicked: Workspace.send({op: "close", id: box.boxId})
                }
            }
            Rectangle {
                width: parent.width
                height: 1
                anchors.bottom: parent.bottom
                color: box.activeFocus ? Theme.mint : Theme.line
            }
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: prompt.implicitHeight + 20
            visible: box.info.message !== "" || box.token !== 0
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
                        Keys.onEscapePressed: terminal.forceActiveFocus()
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
        Terminal {
            id: terminal
            Layout.fillWidth: true
            Layout.fillHeight: true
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
        onAccepted: terminal.confirmPaste(true)
        onRejected: terminal.confirmPaste(false)
    }
}
