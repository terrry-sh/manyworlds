pragma Singleton
import QtQuick

QtObject {
    readonly property bool mac: Qt.platform.os === "osx" || Qt.platform.os === "macos"
    readonly property color base: mac ? "#0e1115" : "#10141c"
    readonly property color rail: mac ? "#0a0d11" : "#161c26"
    readonly property color surface: mac ? "#16191e" : "#1c2431"
    readonly property color hover: mac ? "#22262b" : "#263142"
    readonly property color line: mac ? "#25292e" : "#2b3545"
    readonly property color ink: mac ? "#e2e4e8" : "#e5ebf5"
    readonly property color muted: mac ? "#94999f" : "#9daec4"
    readonly property color mint: "#80e1c3"
    readonly property color selected: mac ? "#2b3035" : "#223c3c"
    readonly property color amber: "#ffca81"
    readonly property color red: "#ff929e"

    function statusColor(status) {
        switch (status) {
        case "waiting": return amber
        case "working": return "#94baff"
        case "failed": return red
        case "done": return mint
        default: return muted
        }
    }
}
