import QtQuick
import QtQuick.Controls
import Manyworlds 1.0

Popup {
    id: panel
    required property int boxId
    required property bool ready
    required property var options
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: parent ? Math.min(420, parent.width - 48) : 420
    padding: 16
    modal: true
    focus: true
    background: Rectangle { color: Theme.surface; radius: 10; border.color: Theme.line }
    contentItem: Column {
        spacing: 12
        Row {
            width: parent.width
            Label {
                width: parent.width - closeButton.width
                text: "Agent settings"
                font.pixelSize: 16
                font.weight: Font.DemiBold
            }
            ActionButton {
                id: closeButton
                compact: true
                symbol: "close"
                hint: "Close settings"
                onClicked: panel.close()
            }
        }
        ListView {
            width: parent.width
            height: panel.parent ? Math.min(contentHeight, panel.parent.height - 140) : 0
            clip: true
            spacing: 12
            model: panel.options
            ScrollBar.vertical: ScrollBar {}
            delegate: Column {
                id: setting
                required property var modelData
                width: ListView.view.width - 8
                spacing: 5
                Label {
                    width: parent.width
                    text: setting.modelData.name
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.muted
                }
                ComboBox {
                    id: selector
                    width: parent.width
                    model: setting.modelData.choices
                    textRole: "name"
                    valueRole: "value"
                    enabled: panel.ready
                    Accessible.name: setting.modelData.name
                    currentIndex: model.findIndex(item => item.value === setting.modelData.current)
                    displayText: currentText || setting.modelData.current
                    indicator: Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "▾"
                        color: Theme.muted
                    }
                    contentItem: Text {
                        leftPadding: 6
                        rightPadding: selector.indicator.width + 8
                        text: selector.displayText
                        textFormat: Text.PlainText
                        verticalAlignment: Text.AlignVCenter
                        color: Theme.ink
                        elide: Text.ElideRight
                    }
                    delegate: ItemDelegate {
                        required property var modelData
                        required property int index
                        width: selector.width
                        highlighted: selector.highlightedIndex === index
                        contentItem: Text {
                            text: parent.modelData.name
                            textFormat: Text.PlainText
                            color: Theme.ink
                            elide: Text.ElideRight
                        }
                    }
                    onActivated: index => {
                        const value = model[index].value
                        if (value !== setting.modelData.current)
                            Workspace.send({op: "configure", id: panel.boxId, option: setting.modelData.id, value: value})
                    }
                }
            }
        }
    }
}
