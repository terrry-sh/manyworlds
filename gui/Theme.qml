pragma Singleton
import QtQuick

QtObject {
    readonly property color base: "#10141c"
    readonly property color rail: "#161c26"
    readonly property color surface: "#1c2431"
    readonly property color hover: "#263142"
    readonly property color line: "#2b3545"
    readonly property color ink: "#e5ebf5"
    readonly property color muted: "#9daec4"
    readonly property color mint: "#80e1c3"
    readonly property color selected: "#223c3c"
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
