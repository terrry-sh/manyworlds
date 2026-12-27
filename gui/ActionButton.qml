import QtQuick
import QtQuick.Controls
import Manyworlds 1.0

Button {
    id: button
    property string symbol: ""
    property string hint: ""
    property bool primary: false
    property bool compact: false
    readonly property color ink: primary ? "#0e302a" : symbol === "close" && hovered
                                 ? Theme.red : hovered ? Theme.ink : Theme.muted
    focusPolicy: Qt.NoFocus
    hoverEnabled: true
    horizontalPadding: compact ? 4 : text ? 11 : 5
    verticalPadding: compact ? 4 : text ? 7 : 5
    opacity: enabled ? 1 : 0.45
    Accessible.name: text || hint
    ToolTip.visible: hovered && hint !== ""
    ToolTip.delay: 550
    ToolTip.text: hint
    background: Rectangle {
        radius: 6
        color: button.primary ? (button.hovered ? "#a2f0d8" : Theme.mint)
                              : button.hovered ? Theme.hover : "transparent"
        opacity: button.down ? 0.75 : 1
    }
    contentItem: Item {
        implicitWidth: row.implicitWidth
        implicitHeight: row.implicitHeight
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 7
            Icon {
                implicitHeight: button.compact ? 14 : 18
                implicitWidth: implicitHeight
                visible: button.symbol !== ""
                symbol: button.symbol
                ink: button.ink
            }
            Text {
                visible: text !== ""
                text: button.text
                textFormat: Text.PlainText
                color: button.ink
                font.pixelSize: 13
                font.weight: button.primary ? Font.DemiBold : Font.Medium
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
