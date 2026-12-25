import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

ApplicationWindow {
    id: app
    visible: true
    title: "Manyworlds"
    width: 1150
    height: 750
    minimumWidth: 620
    minimumHeight: 380
    color: Theme.base
    font.pixelSize: 13
    palette.window: Theme.surface
    palette.windowText: Theme.ink
    palette.base: Theme.base
    palette.text: Theme.ink
    palette.placeholderText: Theme.muted
    palette.button: Theme.hover
    palette.buttonText: Theme.ink
    palette.highlight: Theme.mint
    palette.highlightedText: Theme.base

    function newBox() {
        Workspace.create(Workspace.session, Workspace.windowName, currentDirectory())
    }
    function currentDirectory() {
        for (let i = 0; i < boxes.count; ++i) {
            const box = boxes.itemAt(i)
            if (box.activeFocus) return box.info.cwd
        }
        return boxes.count ? boxes.itemAt(0).info.cwd : ""
    }
    function browse() {
        Workspace.browse(currentDirectory())
    }
    function newGroup(session) {
        creation.session = session
        name.clear()
        creation.open()
    }
    Shortcut { sequence: "Ctrl+Shift+D"; enabled: Workspace.online; onActivated: app.newBox() }
    Shortcut { sequence: "Ctrl+Shift+T"; enabled: Workspace.online; onActivated: app.newGroup(false) }
    Shortcut { sequence: "Ctrl+Shift+N"; enabled: Workspace.online; onActivated: app.newGroup(true) }
    Shortcut { sequence: "Ctrl+Shift+B"; onActivated: sidebar.visible = !sidebar.visible }
    Shortcut { sequence: "Ctrl+Shift+E"; enabled: Workspace.online; onActivated: app.browse() }
    Connections {
        target: Workspace
        function onFocusRequested(id) {
            for (let i = 0; i < boxes.count; ++i) {
                const box = boxes.itemAt(i)
                if (box && box.boxId === id) {
                    box.activate()
                    return
                }
            }
        }
        function onError(message) {
            errorText.text = message
            hideError.restart()
        }
        function onOnlineChanged() {
            if (!Workspace.online) creation.close()
        }
    }
    RowLayout {
        anchors.fill: parent
        spacing: 0
        Sidebar {
            id: sidebar
            Layout.fillHeight: true
            onNewSession: app.newGroup(true)
        }
        Rectangle { visible: sidebar.visible; width: 1; Layout.fillHeight: true; color: Theme.line }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            RowLayout {
                Layout.leftMargin: 12
                Layout.rightMargin: 14
                Layout.preferredHeight: 56
                spacing: 8
                ActionButton {
                    symbol: "sidebar"
                    hint: "Toggle sidebar  ·  Ctrl+Shift+B"
                    onClicked: sidebar.visible = !sidebar.visible
                }
                Text {
                    Layout.fillWidth: true
                    text: Workspace.session ? Workspace.session + "   /   " + Workspace.windowName : "Workspace"
                    textFormat: Text.PlainText
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    color: Theme.ink
                    elide: Text.ElideMiddle
                }
                ActionButton {
                    text: viewport.width > 640 ? "New window" : ""
                    symbol: "window"
                    hint: "New window  ·  Ctrl+Shift+T"
                    enabled: Workspace.online
                    onClicked: app.newGroup(false)
                }
                ActionButton {
                    text: viewport.width > 540 ? "Files" : ""
                    symbol: "folder"
                    hint: "Browse files  ·  Ctrl+Shift+E"
                    enabled: Workspace.online
                    onClicked: app.browse()
                }
                ActionButton {
                    primary: true
                    text: "New box"
                    symbol: boxes.count ? "split" : "plus"
                    hint: "New box  ·  Ctrl+Shift+D"
                    enabled: Workspace.online
                    onClicked: app.newBox()
                }
            }
            Rectangle { height: 1; Layout.fillWidth: true; color: Theme.line }
            Flickable {
                id: viewport
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: Math.max(width, boxes.count * 240)
                contentHeight: height
                interactive: false // Leave pointer drags and wheel events to terminals.
                ScrollBar.horizontal: ScrollBar {
                    policy: viewport.contentWidth > viewport.width ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                }
                onWidthChanged: Qt.callLater(revealFocus)
                // SplitView assigns positions during polish, after model changes.
                function revealFocus() {
                    if (contentWidth <= width) {
                        contentX = 0
                        return
                    }
                    for (let i = 0; i < boxes.count; ++i) {
                        const box = boxes.itemAt(i)
                        if (!box || !box.activeFocus) continue
                        contentX = Math.max(0, Math.min(box.x, Math.max(contentX, box.x + box.width - width)))
                        return
                    }
                }
                SplitView {
                    id: splits
                    width: viewport.contentWidth
                    height: viewport.height - (width > viewport.width ? 12 : 0)
                    handle: Rectangle {
                        implicitWidth: 6
                        color: SplitHandle.hovered || SplitHandle.pressed ? Theme.mint : Theme.rail
                    }
                    Repeater {
                        id: boxes
                        model: Workspace
                        delegate: Box {
                            required property int index
                            SplitView.minimumWidth: 210
                            implicitWidth: Math.floor((splits.width + 6) / Math.max(1, boxes.count)) - 6
                            focus: index === 0
                            onActiveFocusChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
                            onXChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
                            onWidthChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
                        }
                        onItemRemoved: Qt.callLater(restoreFocus)
                        function restoreFocus() {
                            // A window switch also removes rows. Preserve explicit
                            // focus on a newly selected box or its agent reply.
                            if (!count || creation.visible) return
                            for (let i = 0; i < count; ++i)
                                if (itemAt(i).activeFocus) return
                            itemAt(0).forceActiveFocus()
                        }
                    }
                }
            }
        }
    }
    Column {
        visible: boxes.count === 0
        x: viewport.mapToItem(app.contentItem, viewport.width / 2, 0).x - width / 2
        anchors.verticalCenter: parent.verticalCenter
        spacing: 12
        Icon {
            symbol: "worlds"
            ink: Theme.mint
            width: 48; height: 48
            anchors.horizontalCenter: parent.horizontalCenter
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Workspace.online ? "Open your first box" : "Waiting for the server"
            font.pixelSize: 21
            font.weight: Font.DemiBold
            color: Theme.ink
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(400, viewport.width - 48)
            text: Workspace.online ? "Start a shell here or run mw new in a project directory."
                                   : "Run mw serve in a terminal to connect automatically."
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: Theme.muted
        }
        ActionButton {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: Workspace.online
            text: "Start shell"
            symbol: "terminal"
            primary: true
            onClicked: app.newBox()
        }
    }
    Dialog {
        id: creation
        property bool session
        anchors.centerIn: parent
        width: 340
        modal: true
        focus: true
        title: session ? "New session" : "New window"
        standardButtons: Dialog.Ok | Dialog.Cancel
        onOpened: name.forceActiveFocus()
        onAccepted: {
            const value = name.text.trim()
            if (value)
                Workspace.create(session ? value : Workspace.session, session ? "Terminal" : value)
        }
        contentItem: TextField {
            id: name
            placeholderText: creation.session ? "Session name" : "Window name"
            onAccepted: if (text.trim()) creation.accept()
        }
    }
    Label {
        id: errorText
        visible: hideError.running
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 18
        anchors.horizontalCenter: parent.horizontalCenter
        padding: 12
        textFormat: Text.PlainText
        color: Theme.red
        background: Rectangle { radius: 6; color: Theme.surface }
        Timer { id: hideError; interval: 5000 }
    }
}
