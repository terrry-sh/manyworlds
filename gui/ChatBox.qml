import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Manyworlds 1.0

FocusScope {
    id: chat
    required property int boxId
    required property var info
    readonly property int token: info.token || 0
    property bool sending: false
    property string error: ""
    property var files: []
    property var options: []
    property var plan: []
    readonly property string modelName: {
        const model = options.find(o => o.id === "model")
        if (!model) return "Settings"
        const selected = model.choices.find(c => c.value === model.current)
        const name = selected ? selected.name : model.current
        return name.length > 24 ? name.slice(0, 23) + "…" : name
    }
    clip: true

    function activate() {
        if (token) permission.forceActiveFocus()
        else editor.forceActiveFocus()
    }
    function submit() {
        if (!info.ready || sending || !editor.text.trim()) return
        error = ""
        sending = true
        stream.prompt(editor.text, files)
    }
    function attachFiles(urls) {
        const next = files.slice()
        error = ""
        for (const url of urls) {
            const path = stream.localPath(url)
            if (!path) {
                error = "Select local files."
                return
            }
            if (!next.includes(path)) next.push(path)
        }
        if (next.length > 16) {
            error = "Attach at most 16 files."
            return
        }
        files = next
        editor.forceActiveFocus()
    }
    onTokenChanged: {
        if (activeFocus) Qt.callLater(activate)
        if (permission) permission.contentY = 0
    }
    ListModel { id: messages }
    ChatSettings {
        id: settings
        boxId: chat.boxId
        ready: chat.info.ready
        options: chat.options
    }
    function setMessage(index, row) {
        const previous = messages.get(index)
        const hasDiff = !!(row.diffs && row.diffs.length)
        // Automatically reveal a newly proposed edit, but respect manual
        // collapse across subsequent status and output updates.
        const expanded = hasDiff && (!previous || !previous.diffs.count)
                         || !!(previous && previous.expanded)
        messages.set(index, {
            role: row.role, text: row.text, status: row.status, expanded: expanded,
            kind: row.kind || "", input: row.input || "", output: row.output || "",
            result: row.result || "", diffs: row.diffs || []
        })
    }
    FileDialog {
        id: picker
        title: "Attach files to prompt"
        fileMode: FileDialog.OpenFiles
        currentFolder: stream.folderUrl(chat.info.cwd)
        onAccepted: chat.attachFiles(selectedFiles)
    }
    ChatStream {
        id: stream
        Component.onCompleted: attach(chat.boxId)
        onSubmitted: error => {
            chat.sending = false
            chat.error = error
            if (!error) {
                history.follow = true
                Qt.callLater(history.scrollToEnd)
                editor.clear()
                chat.files = []
            }
        }
        onReceived: event => {
            switch (event.event) {
            case "history":
                chat.options = event.options || []
                chat.plan = event.plan || []
                history.follow = true
                messages.clear()
                for (const row of event.messages) chat.setMessage(messages.count, row)
                break
            case "config":
                chat.options = event.options
                return
            case "plan":
                chat.plan = event.plan
                return
            case "message":
                chat.setMessage(event.index, event.message)
                break
            case "append":
                const last = messages.count - 1
                messages.setProperty(last, "text", messages.get(last).text + event.text)
                break
            case "remove":
                messages.remove(0)
                break
            default:
                if (event.error) chat.error = event.error
                return
            }
            if (history.follow) Qt.callLater(history.scrollToEnd)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 9
        spacing: 7
        ChatPlan {
            Layout.fillWidth: true
            visible: chat.plan.length > 0 && chat.height > 200
            steps: chat.plan
            maxHeight: Math.min(175, chat.height * 0.23)
        }
        ListView {
            id: history
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            spacing: 10
            model: messages
            boundsBehavior: Flickable.StopAtBounds
            // Markdown and tool details can change height after the stream
            // event. Stay pinned until the reader scrolls away from the end.
            property bool follow: true
            onMovementStarted: follow = false
            onMovementEnded: follow = atYEnd
            onContentHeightChanged: if (follow) Qt.callLater(scrollToEnd)
            onHeightChanged: if (follow) Qt.callLater(scrollToEnd)
            ScrollBar.vertical: ScrollBar {
                onPressedChanged: history.follow = !pressed && history.atYEnd
            }
            function scrollToEnd() {
                if (!follow || !count) return
                forceLayout()
                positionViewAtEnd()
            }
            Label {
                anchors.centerIn: parent
                width: parent.width
                visible: !messages.count
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: chat.info.ready ? "What would you like to work on?" : "Connecting to agent…"
                color: Theme.muted
                font.pixelSize: 15
            }
            delegate: Loader {
                id: row
                required property var model
                required property int index
                width: history.width - 10
                sourceComponent: model.role === "tool" ? toolCard : message
                Component {
                    id: toolCard
                    ToolCard {
                        entry: row.model
                        onToggle: messages.setProperty(row.index, "expanded", !entry.expanded)
                    }
                }
                Component {
                    id: message
                    Rectangle {
                        readonly property string role: row.model.role
                        implicitHeight: body.height + 12
                        color: role === "user" ? Theme.selected : "transparent"
                        radius: 8
                        Column {
                            id: body
                            x: 10; y: 6
                            width: parent.width - 20
                            spacing: 4
                            Text {
                                text: role === "user" ? "You" : role.charAt(0).toUpperCase() + role.slice(1)
                                textFormat: Text.PlainText
                                color: role === "error" ? Theme.red : role === "agent" ? Theme.mint : Theme.muted
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            ChatMarkdown {
                                width: parent.width
                                visible: role === "agent"
                                source: visible ? row.model.text : ""
                            }
                            TextEdit {
                                width: parent.width
                                visible: role !== "agent"
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                textFormat: TextEdit.PlainText
                                text: visible ? row.model.text : ""
                                color: Theme.ink
                                font.pixelSize: 14
                            }
                        }
                    }
                }
            }
        }
        Label {
            Layout.fillWidth: true
            visible: chat.error.length > 0
            text: chat.error
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.red
        }
        Flickable {
            id: permission
            visible: chat.token !== 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(choices.height, Math.max(48, chat.height - 72), 250)
            contentHeight: choices.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ScrollBar {}
            Column {
                id: choices
                width: parent.width - 8
                spacing: 7
                Label {
                    text: "Permission requested"
                    font.weight: Font.DemiBold
                    color: Theme.amber
                }
                TextEdit {
                    width: parent.width
                    text: chat.info.message
                    textFormat: TextEdit.PlainText
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    color: Theme.ink
                }
                Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: chat.info.options || []
                        delegate: Button {
                            id: choice
                            required property var modelData
                            width: Math.min(implicitWidth, choices.width)
                            text: modelData.name
                            horizontalPadding: 12
                            verticalPadding: 8
                            background: Rectangle {
                                color: choice.hovered || choice.down ? Theme.hover : Theme.surface
                                radius: 6
                                border.color: choice.visualFocus ? Theme.mint : Theme.line
                            }
                            contentItem: Text {
                                text: choice.text
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                verticalAlignment: Text.AlignVCenter
                                color: choice.modelData.kind.startsWith("reject") ? Theme.red : Theme.ink
                            }
                            onClicked: Workspace.send({op: "answer", id: chat.boxId,
                                                       token: chat.token, text: modelData.optionId})
                        }
                    }
                }
            }
        }
        ListView {
            id: attachments
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            visible: !chat.token && chat.info.running && count > 0
            clip: true
            orientation: ListView.Horizontal
            spacing: 6
            model: chat.files
            ScrollBar.horizontal: ScrollBar {}
            delegate: Rectangle {
                id: chip
                required property string modelData
                required property int index
                height: 26
                width: Math.min(attachments.width, filename.implicitWidth + 46)
                color: Theme.selected
                radius: 6
                Text {
                    id: filename
                    anchors.left: parent.left
                    anchors.leftMargin: 9
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 36
                    text: chip.modelData.split("/").pop()
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    color: Theme.ink
                    font.pixelSize: 12
                }
                ActionButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    compact: true
                    symbol: "close"
                    hint: "Remove " + chip.modelData
                    enabled: !chat.sending
                    onClicked: chat.files = chat.files.filter((_, i) => i !== chip.index)
                }
            }
        }
        Rectangle {
            visible: !chat.token && chat.info.running
            Layout.fillWidth: true
            implicitHeight: Math.min(Math.max(42, editor.implicitHeight), Math.max(42, chat.height * 0.32))
            radius: 8
            color: Theme.surface
            border.color: editor.activeFocus ? Theme.mint : Theme.line
            ScrollView {
                anchors.fill: parent
                anchors.margins: 2
                clip: true
                TextArea {
                    id: editor
                    focus: true
                    padding: 9
                    readOnly: chat.sending
                    placeholderText: "Message agent…"
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    background: null
                    Keys.onPressed: event => {
                        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                && event.modifiers === Qt.NoModifier && !inputMethodComposing) {
                            event.accepted = true
                            chat.submit()
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            ActionButton {
                symbol: "attach"
                hint: "Attach files to prompt"
                visible: chat.info.running && !chat.token
                enabled: !chat.sending && chat.files.length < 16
                onClicked: picker.open()
            }
            ActionButton {
                visible: chat.options.length > 0 && !chat.token && chat.info.running
                enabled: chat.info.ready && !chat.sending
                symbol: "settings"
                hint: "Agent settings"
                text: chat.width > 495 ? chat.modelName : ""
                onClicked: settings.open()
            }
            Label {
                Layout.fillWidth: true
                font.pixelSize: 12
                color: Theme.statusColor(chat.info.status)
                elide: Text.ElideRight
                text: !chat.info.running ? "Disconnected" : chat.token ? "Waiting for permission" :
                      chat.info.canCancel ? "Working…" : !chat.info.ready ? "Please wait…" :
                      chat.width > (chat.options.length ? 600 : 345) ? "Enter to send · Shift+Enter for newline" : "Ready"
            }
            ActionButton {
                visible: chat.info.canCancel
                text: "Stop"
                symbol: "stop"
                onClicked: Workspace.send({op: "cancel", id: chat.boxId})
            }
            ActionButton {
                visible: chat.info.ready
                primary: true
                text: "Send"
                symbol: "up"
                enabled: !chat.sending && editor.text.trim().length > 0
                onClicked: chat.submit()
            }
        }
    }
    DropArea {
        anchors.fill: parent
        enabled: chat.info.running && !chat.token && !chat.sending
        onEntered: drag => drag.accepted = drag.hasUrls
        onDropped: drop => {
            chat.attachFiles(drop.urls)
            drop.acceptProposedAction()
        }
        Rectangle {
            anchors.fill: parent
            visible: parent.containsDrag
            color: Theme.surface
            opacity: 0.92
            radius: 8
            border.color: Theme.mint
            Label { anchors.centerIn: parent; text: "Drop files to attach"; color: Theme.mint }
        }
    }
}
