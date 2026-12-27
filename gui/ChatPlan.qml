import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Manyworlds 1.0

Rectangle {
    id: plan
    required property var steps
    required property real maxHeight
    readonly property int done: steps.filter(s => s.status === "completed").length
    property bool expanded: true
    implicitHeight: header.height + (list.visible ? list.height + 7 : 0)
    color: Theme.surface
    radius: 7
    AbstractButton {
        id: header
        width: parent.width
        height: 32
        Accessible.name: "Plan " + plan.done + " of " + plan.steps.length
        onClicked: plan.expanded = !plan.expanded
        contentItem: RowLayout {
            spacing: 8
            Item { implicitWidth: 3 }
            Text { text: plan.expanded ? "▾" : "▸"; color: Theme.muted }
            Text { text: "Plan"; color: Theme.ink; font.weight: Font.DemiBold }
            Rectangle {
                Layout.fillWidth: true
                height: 3
                radius: 2
                color: Theme.line
                Rectangle {
                    height: parent.height
                    width: parent.width * plan.done / Math.max(1, plan.steps.length)
                    radius: 2
                    color: Theme.mint
                }
            }
            Text { text: plan.done + " / " + plan.steps.length; color: Theme.muted }
            Item { implicitWidth: 3 }
        }
    }
    ListView {
        id: list
        x: 10; y: header.height
        width: parent.width - 20
        visible: plan.expanded && plan.maxHeight > 60
        height: Math.min(contentHeight, Math.max(0, plan.maxHeight - 40))
        clip: true
        spacing: 5
        model: plan.steps
        ScrollBar.vertical: ScrollBar {}
        onModelChanged: Qt.callLater(revealCurrent)
        function revealCurrent() {
            const index = plan.steps.findIndex(step => step.status === "in_progress")
            if (index >= 0) positionViewAtIndex(index, ListView.Contain)
        }
        delegate: RowLayout {
            required property var modelData
            readonly property bool done: modelData.status === "completed"
            readonly property bool active: modelData.status === "in_progress"
            width: list.width - 8
            spacing: 7
            Text {
                Layout.preferredWidth: 14
                text: parent.done ? "✓" : parent.active ? "●" : "○"
                color: parent.done ? Theme.mint : parent.active ? Theme.amber : Theme.muted
            }
            Text {
                Layout.fillWidth: true
                text: parent.modelData.text
                textFormat: Text.PlainText
                color: parent.active ? Theme.ink : Theme.muted
                font.strikeout: parent.done
                wrapMode: Text.Wrap
            }
        }
    }
}
