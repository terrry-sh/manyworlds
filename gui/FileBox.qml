import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

FocusScope {
    id: root
    required property int boxId
    required property int ownerId
    required property string path
    required property bool browser
    property bool hidden: false
    property var view: ({})
    property bool loading: true
    property bool openWhenReady: false
    property string previousFolder
    readonly property var entries: view.entries || []
    readonly property string selected: entries[list.currentIndex] ? entries[list.currentIndex].name : ""
    readonly property string selectedPath: selected ? (path === "/" ? "/" : path + "/") + selected : path

    function sizeLabel(bytes) {
        if (bytes === null || bytes === undefined) return "—"
        if (bytes < 1024) return bytes + " B"
        if (bytes < 1048576) return (bytes / 1024).toFixed(1) + " KiB"
        if (bytes < 1073741824) return (bytes / 1048576).toFixed(1) + " MiB"
        return (bytes / 1073741824).toFixed(1) + " GiB"
    }
    function reload() {
        debounce.stop()
        loading = true
        reader.load(boxId, path, hidden, filter.text)
    }
    function navigate(target) {
        if (!browser || !target) return
        list.forceActiveFocus()
        if (target === path) reload()
        else Workspace.send({op: "open_path", id: boxId, path: target})
    }
    function openSelected() {
        if (selected && !loading) navigate(selectedPath)
    }
    function resetPath() {
        const old = location.text
        const slash = old.lastIndexOf("/")
        previousFolder = (old.slice(0, slash) || "/") === path ? old.slice(slash + 1) : ""
        view = {}
        location.text = path
        location.cursorPosition = path.length
        filter.clear()
        openWhenReady = false
        previewText.cursorPosition = 0
        scroller.contentItem.contentY = 0
        reload()
    }
    function copy() {
        if (loading) return
        reader.copyPath(selectedPath)
        copied.restart()
    }
    function toggleHidden() {
        hidden = !hidden
        reload()
        list.forceActiveFocus()
    }
    Component.onCompleted: resetPath()
    onPathChanged: if (reader) resetPath()

    FileReader {
        id: reader
        onLoaded: result => {
            if (debounce.running) return
            const previous = root.previousFolder || root.selected
            root.previousFolder = ""
            root.view = result
            root.loading = false
            if (root.browser) {
                const found = previous ? root.entries.findIndex(item => item.name === previous) : -1
                list.currentIndex = root.entries.length ? Math.max(0, found) : -1
                if (found >= 0) list.positionViewAtIndex(found, ListView.Contain)
                if (root.openWhenReady) {
                    root.openWhenReady = false
                    if (filter.activeFocus) root.openSelected()
                }
            }
        }
    }
    Timer { id: debounce; interval: 100; onTriggered: root.reload() }
    Timer { id: copied; interval: 1400 }

    Keys.onPressed: event => {
        const ctrl = event.modifiers & Qt.ControlModifier
        if (event.key === Qt.Key_Escape && ownerId) Workspace.selectBox(ownerId)
        else if (event.key === Qt.Key_F5) root.reload()
        else if (ctrl && event.key === Qt.Key_L && browser) {
            location.forceActiveFocus()
            location.selectAll()
        } else if (ctrl && event.key === Qt.Key_F && browser) {
            filter.forceActiveFocus()
            filter.selectAll()
        } else if (ctrl && browser && (Theme.mac
                   ? (event.modifiers & Qt.ShiftModifier) && (event.key === Qt.Key_Period || event.key === Qt.Key_Greater)
                   : event.key === Qt.Key_H)) root.toggleHidden()
        else if (!location.activeFocus && !filter.activeFocus && event.key === Qt.Key_Y) root.copy()
        else return
        event.accepted = true
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        Rectangle {
            Layout.fillWidth: true
            color: Theme.rail
            implicitHeight: root.browser ? 85 : 44
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 7
                spacing: 6
                RowLayout {
                    spacing: 3
                    ActionButton {
                        visible: root.browser
                        enabled: root.path !== "/"
                        symbol: "up"
                        hint: "Parent folder  ·  Backspace"
                        onClicked: root.navigate("..")
                    }
                    TextField {
                        id: location
                        Layout.fillWidth: true
                        Layout.minimumWidth: 40
                        readOnly: !root.browser
                        selectByMouse: true
                        font.pixelSize: 13
                        onAccepted: {
                            const next = location.text
                            location.text = root.path
                            root.navigate(next)
                        }
                        onActiveFocusChanged: if (!activeFocus) location.text = root.path
                        Keys.onEscapePressed: event => {
                            if (root.browser) list.forceActiveFocus()
                            else event.accepted = false
                        }
                        background: Rectangle {
                            color: Theme.base
                            radius: 5
                            border.color: location.activeFocus ? Theme.mint : Theme.line
                        }
                    }
                    ActionButton {
                        symbol: "refresh"
                        hint: "Refresh  ·  F5"
                        onClicked: root.reload()
                    }
                }
                RowLayout {
                    visible: root.browser
                    TextField {
                        id: filter
                        Layout.fillWidth: true
                        Layout.minimumWidth: 40
                        placeholderText: "Filter files  /"
                        selectByMouse: true
                        maximumLength: 255
                        onTextEdited: {
                            root.openWhenReady = false
                            root.loading = true
                            debounce.restart()
                        }
                        onAccepted: {
                            if (root.loading) root.openWhenReady = true
                            else root.openSelected()
                        }
                        Keys.onDownPressed: list.forceActiveFocus()
                        Keys.onEscapePressed: {
                            clear()
                            root.reload()
                            list.forceActiveFocus()
                        }
                        background: Rectangle {
                            color: Theme.base
                            radius: 5
                            border.color: filter.activeFocus ? Theme.mint : Theme.line
                        }
                    }
                    CheckBox {
                        id: showHidden
                        checked: root.hidden
                        text: "Hidden"
                        focusPolicy: Qt.NoFocus
                        padding: 5
                        spacing: 6
                        indicator: Rectangle {
                            x: showHidden.leftPadding
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: 14
                            implicitHeight: 14
                            radius: 3
                            border.color: showHidden.checked ? Theme.mint : Theme.muted
                            color: showHidden.checked ? Theme.mint : Theme.base
                            Text {
                                anchors.centerIn: parent
                                text: "✓"
                                color: Theme.base
                                font.pixelSize: 12
                                visible: showHidden.checked
                            }
                        }
                        onClicked: root.toggleHidden()
                    }
                }
            }
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            ListView {
                id: list
                anchors.fill: parent
                anchors.margins: 5
                visible: root.browser
                focus: root.browser
                model: root.entries
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationWraps: false
                ScrollBar.vertical: ScrollBar {}
                Keys.onReturnPressed: root.openSelected()
                Keys.onEnterPressed: root.openSelected()
                Keys.onRightPressed: root.openSelected()
                Keys.onLeftPressed: root.navigate("..")
                Keys.onEscapePressed: {
                    filter.clear()
                    root.reload()
                }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Slash) {
                        filter.forceActiveFocus()
                        filter.selectAll()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Backspace) {
                        root.navigate("..")
                        event.accepted = true
                    }
                }
                delegate: ItemDelegate {
                    id: row
                    required property int index
                    required property var modelData
                    width: list.width - 8
                    height: 32
                    padding: 7
                    hoverEnabled: true
                    focusPolicy: Qt.NoFocus
                    onClicked: {
                        list.forceActiveFocus()
                        list.currentIndex = index
                    }
                    onDoubleClicked: {
                        list.currentIndex = index
                        root.openSelected()
                    }
                    background: Rectangle {
                        radius: 5
                        color: row.ListView.isCurrentItem ? Theme.selected
                               : row.hovered ? Theme.hover : "transparent"
                    }
                    contentItem: RowLayout {
                        spacing: 8
                        Icon {
                            symbol: row.modelData.directory ? "folder" : "file"
                            ink: row.modelData.directory ? Theme.mint : Theme.muted
                        }
                        Text {
                            id: entryName
                            Layout.fillWidth: true
                            text: row.modelData.name + (row.modelData.link ? " ↗" : "")
                            textFormat: Text.PlainText
                            elide: Text.ElideMiddle
                            color: Theme.ink
                            font.pixelSize: 13
                        }
                        Text {
                            visible: !row.modelData.directory
                            text: root.sizeLabel(row.modelData.size)
                            color: Theme.muted
                            font.pixelSize: 12
                        }
                    }
                    ToolTip {
                        visible: row.hovered && entryName.truncated
                        delay: 700
                        contentItem: Text {
                            text: row.modelData.name
                            textFormat: Text.PlainText
                            color: Theme.ink
                        }
                        background: Rectangle { color: Theme.hover; radius: 5 }
                    }
                }
            }
            ScrollView {
                id: scroller
                anchors.fill: parent
                visible: !root.browser && !!root.view.text
                TextArea {
                    id: previewText
                    readOnly: true
                    focus: !root.browser
                    selectByMouse: true
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    font.family: "monospace"
                    font.pixelSize: 14
                    padding: 12
                    background: null
                    text: root.view.text || ""
                }
            }
            Image {
                id: picture
                anchors.fill: parent
                anchors.margins: 10
                visible: !!root.view.data
                source: visible ? "data:image/" + root.view.format + ";base64," + root.view.data : ""
                fillMode: Image.PreserveAspectFit
                sourceSize: Qt.size(2048, 2048)
                asynchronous: true
                cache: false
            }
            Text {
                anchors.centerIn: parent
                width: parent.width - 32
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                font.pixelSize: 13
                color: root.view.error ? Theme.red : Theme.muted
                text: root.view.error || (root.loading ? "Loading…" :
                      root.browser ? (list.count ? "" : filter.text ? "No matches" : "Empty folder") :
                      picture.status === Image.Error ? "Cannot decode this image" :
                      root.view.size === 0 && !root.view.text ? "Empty file" : "")
            }
        }
        Rectangle {
            Layout.fillWidth: true
            color: Theme.rail
            implicitHeight: 36
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 4
                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    font.pixelSize: 12
                    color: Theme.muted
                    text: copied.running ? "Path copied" : root.view.error ? "Unavailable" :
                          root.browser ? (root.view.truncated ? "2,000+ items · Filter to narrow" :
                          list.count + (list.count === 1 ? " item" : " items")) +
                          (root.view.skipped ? " · " + root.view.skipped + " skipped" : "") :
                          (root.view.format || "").toUpperCase() + "  ·  " + root.sizeLabel(root.view.size)
                          + (root.view.truncated ? "  ·  Truncated" : "")
                }
                ActionButton {
                    symbol: "copy"
                    text: root.width > 325 ? "Copy path" : ""
                    hint: "Copy selected path  ·  Y"
                    onClicked: root.copy()
                }
            }
        }
    }
}
