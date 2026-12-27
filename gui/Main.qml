import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0
import "Tiles.js" as Tiles

ApplicationWindow {
    id: app
    visible: true
    title: "Manyworlds"
    width: Theme.mac ? 1280 : 1150
    height: 750
    minimumWidth: 620
    minimumHeight: 380
    color: Theme.mac ? Theme.rail : Theme.base
    Component.onCompleted: {
        if (Theme.mac && typeof topPadding !== "undefined") app.topPadding = 0
    }
    flags: Theme.mac ? Qt.Window | Qt.ExpandedClientAreaHint | Qt.NoTitleBarBackgroundHint : Qt.Window
    readonly property int titleBarInset: Theme.mac && visibility !== Window.FullScreen ? 84 : 12
    readonly property int titleBarHeight: Theme.mac ? 40 : 56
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
    function focusedBox() {
        for (let i = 0; i < boxes.count; ++i) {
            const box = boxes.itemAt(i)
            if (box && box.focus) return box
        }
        return boxes.count ? boxes.itemAt(0) : null
    }
    function currentDirectory() {
        const box = focusedBox()
        return box ? box.info.cwd : ""
    }
    function split(box, direction) {
        if (!box) return newBox()
        if (direction === "auto") direction = box.width > box.height * 1.5 ? "right" : "down"
        viewport.zoom = 0
        Workspace.send({op: "new", session: Workspace.session, window: Workspace.windowName,
                        cwd: box.info.cwd, split: {target: box.boxId, direction: direction}})
    }
    function moveFocus(direction) {
        const box = focusedBox()
        if (!box || boxes.count < 2) return
        const plan = viewport.zoom ? Tiles.arrange(viewport.tree, viewport.contentWidth,
                        viewport.contentHeight, 0, viewport.ratios) : viewport.plan
        const next = Tiles.neighbor(plan.cells, box.boxId, direction, splits.width, splits.height)
        if (viewport.zoom) viewport.zoom = next
        Workspace.selectBox(next)
    }
    function toggleZoom(box) {
        if (!box || boxes.count < 2) return
        viewport.zoom = viewport.zoom === box.boxId ? 0 : box.boxId
        box.forceActiveFocus()
    }
    function browse() {
        Workspace.browse(currentDirectory())
    }
    function newGroup(session) {
        creation.session = session
        name.clear()
        creation.open()
    }
    component SplitAction: Action {
        required property string direction
        enabled: Workspace.online
        text: "Split " + (direction === "auto" ? "to fit" : direction)
        onTriggered: app.split(app.focusedBox(), direction)
    }
    SplitAction { id: splitRight; direction: "right"; shortcut: Theme.mac ? "Ctrl+D" : "Ctrl+Shift+D" }
    SplitAction { id: splitDown; direction: "down"; shortcut: Theme.mac ? "Ctrl+Shift+D" : "Ctrl+Shift+S" }
    SplitAction { id: splitLeft; direction: "left"; shortcut: Theme.mac ? "Ctrl+Shift+Left" : "" }
    SplitAction { id: splitUp; direction: "up"; shortcut: Theme.mac ? "Ctrl+Shift+Up" : "" }
    SplitAction { id: bestFit; direction: "auto"; shortcut: Theme.mac ? "Ctrl+Return" : "" }
    Action {
        id: zoomBox
        text: viewport.zoom ? "Restore layout" : "Zoom box"
        shortcut: "Ctrl+Shift+Return"
        enabled: boxes.count > 1
        onTriggered: app.toggleZoom(app.focusedBox())
    }
    Action { id: balance; text: "Balance splits"; enabled: boxes.count > 1; onTriggered: viewport.ratios = ({}) }
    Action {
        id: addWindow
        text: "New window"
        shortcut: Theme.mac ? "Ctrl+T" : "Ctrl+Shift+T"
        enabled: Workspace.online
        onTriggered: app.newGroup(false)
    }
    Action {
        id: addSession
        text: "New session"
        shortcut: Theme.mac ? "Ctrl+N" : "Ctrl+Shift+N"
        enabled: Workspace.online
        onTriggered: app.newGroup(true)
    }
    Action { id: toggleSidebar; text: "Toggle sidebar"; shortcut: Theme.mac ? "Ctrl+/" : "Ctrl+Shift+B"; onTriggered: sidebar.visible = !sidebar.visible }
    Action { id: openFiles; text: "Browse files"; shortcut: "Ctrl+Shift+E"; enabled: Workspace.online; onTriggered: app.browse() }
    Action {
        id: addChat
        text: "New ACP chat"
        shortcut: "Ctrl+Shift+A"
        enabled: Workspace.online
        onTriggered: {
            directory.text = app.currentDirectory() || Workspace.currentPath()
            chatDialog.open()
        }
    }
    Shortcut { sequence: "Ctrl+Shift+Right"; enabled: Theme.mac; onActivated: splitRight.trigger() }
    Shortcut { sequence: "Ctrl+Shift+Down"; enabled: Theme.mac; onActivated: splitDown.trigger() }
    Shortcut { sequence: "Ctrl+Alt+Left"; enabled: Theme.mac; onActivated: app.moveFocus("left") }
    Shortcut { sequence: "Ctrl+Alt+Right"; enabled: Theme.mac; onActivated: app.moveFocus("right") }
    Shortcut { sequence: "Ctrl+Alt+Up"; enabled: Theme.mac; onActivated: app.moveFocus("up") }
    Shortcut { sequence: "Ctrl+Alt+Down"; enabled: Theme.mac; onActivated: app.moveFocus("down") }
    Shortcut { sequence: "Ctrl+Shift+P"; enabled: Workspace.online; onActivated: commands.visible ? commands.close() : commands.open() }
    CommandPalette {
        id: commands
        actions: [splitRight, splitDown, splitLeft, splitUp, bestFit, zoomBox, balance,
                  openFiles, addChat, addWindow, addSession, toggleSidebar]
    }
    Connections {
        target: Workspace
        function onFocusRequested(id) {
            if (viewport.zoom !== id) viewport.zoom = 0
            for (let i = 0; i < boxes.count; ++i) {
                const box = boxes.itemAt(i)
                if (box && box.boxId === id) {
                    box.activate()
                    return
                }
            }
        }
        function onTilesChanged() {
            if (!Workspace.tiles.some(t => t.id === viewport.zoom) || Workspace.tiles.length < 2)
                viewport.zoom = 0
            if (!Workspace.tiles.length) viewport.ratios = ({})
        }
        function onError(message) {
            errorText.text = message
            hideError.restart()
        }
        function onOnlineChanged() {
            if (!Workspace.online) {
                creation.close()
                chatDialog.close()
                commands.close()
            }
        }
    }
    RowLayout {
        anchors.fill: parent
        spacing: 0
        Sidebar {
            id: sidebar
            titleBarInset: app.titleBarInset
            titleBarHeight: app.titleBarHeight
            Layout.fillHeight: true
            onNewSession: app.newGroup(true)
            onNewWindow: app.newGroup(false)
            onBrowse: app.browse()
            onNewChat: addChat.trigger()
            onShowCommands: commands.open()
            onHideSidebar: sidebar.visible = false
        }
        Rectangle { visible: sidebar.visible && !Theme.mac; width: 1; Layout.fillHeight: true; color: Theme.line }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            RowLayout {
                visible: !Theme.mac || !sidebar.visible
                Layout.leftMargin: app.titleBarInset
                Layout.rightMargin: 14
                Layout.preferredHeight: app.titleBarHeight
                spacing: 8
                ActionButton {
                    symbol: "sidebar"
                    hint: Theme.mac ? "Show sidebar  ⌘/" : "Toggle sidebar  ·  Ctrl+Shift+B"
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
                    MouseArea {
                        enabled: Theme.mac
                        anchors.fill: parent
                        onPositionChanged: if (pressed) app.startSystemMove()
                    }
                }
                ActionButton {
                    text: viewport.width > 640 ? "New window" : ""
                    symbol: "window"
                    hint: Theme.mac ? "New window  ⌘T" : "New window  ·  Ctrl+Shift+T"
                    enabled: Workspace.online
                    onClicked: app.newGroup(false)
                }
                ActionButton {
                    text: viewport.width > 700 ? "Chat" : ""
                    symbol: "chat"
                    hint: Theme.mac ? "New ACP chat  ⇧⌘A" : "New ACP chat  ·  Ctrl+Shift+A"
                    enabled: Workspace.online
                    onClicked: addChat.trigger()
                }
                ActionButton {
                    text: viewport.width > 540 ? "Files" : ""
                    symbol: "folder"
                    hint: Theme.mac ? "Browse files  ⇧⌘E" : "Browse files  ·  Ctrl+Shift+E"
                    enabled: Workspace.online
                    onClicked: app.browse()
                }
                ActionButton {
                    primary: true
                    text: "New box"
                    symbol: boxes.count ? "split" : "plus"
                    hint: Theme.mac ? "New box  ⌘D" : "New box  ·  Ctrl+Shift+D"
                    enabled: Workspace.online
                    onClicked: splitRight.trigger()
                }
            }
            Rectangle { visible: !Theme.mac; height: 1; Layout.fillWidth: true; color: Theme.line }
            Flickable {
                id: viewport
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: Theme.mac ? 7 : 0
                Layout.leftMargin: Theme.mac && !sidebar.visible ? 7 : 0
                Layout.topMargin: Theme.mac ? (sidebar.visible ? 7 : 3) : 0
                clip: true
                property int zoom: 0
                property var ratios: ({})
                readonly property var tree: Tiles.tree(Workspace.tiles)
                readonly property var plan: Tiles.arrange(tree, splits.width, splits.height, zoom, ratios)
                contentWidth: Math.max(width, tree && !zoom ? tree.minW : 0)
                contentHeight: Math.max(height, tree && !zoom ? tree.minH : 0)
                interactive: false // Leave pointer drags and wheel events to terminals.
                ScrollBar.horizontal: ScrollBar {
                    policy: viewport.contentWidth > viewport.width ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                }
                ScrollBar.vertical: ScrollBar {
                    policy: viewport.contentHeight > viewport.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                }
                onWidthChanged: Qt.callLater(revealFocus)
                onHeightChanged: Qt.callLater(revealFocus)
                function revealFocus() {
                    for (let i = 0; i < boxes.count; ++i) {
                        const box = boxes.itemAt(i)
                        if (!box || !box.activeFocus) continue
                        contentX = Math.max(0, Math.min(box.x, Math.max(contentX, box.x + box.width - width)))
                        contentY = Math.max(0, Math.min(box.y, Math.max(contentY, box.y + box.height - height)))
                        return
                    }
                }
                Item {
                    id: splits
                    width: viewport.contentWidth
                    height: viewport.contentHeight
                    Repeater {
                        id: boxes
                        model: Workspace
                        delegate: Box {
                            id: tile
                            required property int index
                            readonly property rect cell: viewport.plan.cells[boxId] || Qt.rect(0, 0, 0, 0)
                            x: cell.x
                            y: cell.y
                            width: cell.width
                            height: cell.height
                            visible: !viewport.zoom || viewport.zoom === boxId
                            zoomed: viewport.zoom === boxId
                            canZoom: boxes.count > 1
                            onSplitRequested: direction => app.split(tile, direction)
                            onZoomRequested: app.toggleZoom(tile)
                            focus: index === 0
                            onActiveFocusChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
                            onXChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
                            onYChanged: if (activeFocus) Qt.callLater(viewport.revealFocus)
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
                    Repeater {
                        model: viewport.plan.handles.length
                        delegate: MouseArea {
                            required property int index
                            readonly property var handle: viewport.plan.handles[index]
                            property real origin
                            readonly property rect region: handle ? handle.rect : Qt.rect(0, 0, 0, 0)
                            x: region.x; y: region.y; width: region.width; height: region.height
                            hoverEnabled: true
                            cursorShape: handle && handle.down ? Qt.SplitVCursor : Qt.SplitHCursor
                            onPressed: mouse => {
                                const p = mapToItem(splits, mouse.x, mouse.y)
                                origin = (handle.down ? p.y : p.x) - handle.cut
                            }
                            onPositionChanged: mouse => {
                                if (!pressed || !handle) return
                                const p = mapToItem(splits, mouse.x, mouse.y)
                                const cut = (handle.down ? p.y : p.x) - origin
                                const next = Object.assign({}, viewport.ratios)
                                next[handle.key] = Math.max(0.01, Math.min(0.99, cut / handle.span))
                                viewport.ratios = next
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                readonly property bool highlight: parent.containsMouse || parent.pressed
                                width: parent.handle && parent.handle.down ? parent.width : highlight ? 3 : 1
                                height: parent.handle && parent.handle.down ? highlight ? 3 : 1 : parent.height
                                color: highlight ? Theme.mint : Theme.line
                                radius: 2
                                visible: !Theme.mac || highlight
                            }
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
            text: Workspace.online ? "Start a shell or chat with a coding agent."
                                   : "Run mw serve in a terminal to connect automatically."
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: Theme.muted
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: Workspace.online
            spacing: 8
            ActionButton {
                text: "Start shell"
                symbol: "terminal"
                primary: true
                onClicked: app.newBox()
            }
            ActionButton {
                text: "New ACP chat"
                symbol: "chat"
                onClicked: addChat.trigger()
            }
        }
    }
    Dialog {
        id: chatDialog
        anchors.centerIn: parent
        width: 440
        modal: true
        focus: true
        title: "New ACP chat"
        onOpened: {
            agentCommand.forceActiveFocus()
            agentCommand.selectAll()
        }
        onAccepted: Workspace.startChat(agentCommand.text.trim(), directory.text)
        contentItem: ColumnLayout {
            spacing: 9
            Label { text: "Agent command" }
            TextField {
                id: agentCommand
                Layout.fillWidth: true
                placeholderText: "e.g. opencode acp"
                selectByMouse: true
                onAccepted: if (startChat.enabled) chatDialog.accept()
            }
            Label {
                text: "Use a local ACP agent. Double-quote paths containing spaces."
                color: Theme.muted
                font.pixelSize: 12
            }
            Label { text: "Working directory"; Layout.topMargin: 6 }
            TextField {
                id: directory
                Layout.fillWidth: true
                selectByMouse: true
                onAccepted: if (startChat.enabled) chatDialog.accept()
            }
            RowLayout {
                Layout.topMargin: 8
                Item { Layout.fillWidth: true }
                ActionButton { text: "Cancel"; onClicked: chatDialog.reject() }
                ActionButton {
                    id: startChat
                    primary: true
                    text: "Start chat"
                    symbol: "chat"
                    enabled: agentCommand.text.trim().length > 0 && directory.text.startsWith("/")
                    onClicked: chatDialog.accept()
                }
            }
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
