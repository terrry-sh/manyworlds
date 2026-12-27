import QtQuick
import Manyworlds 1.0

Canvas {
    required property string symbol
    property color ink: Theme.muted
    implicitWidth: 18
    implicitHeight: 18
    onInkChanged: requestPaint()
    onSymbolChanged: requestPaint()
    onPaint: {
        const c = getContext("2d")
        c.reset()
        c.scale(width / 20, height / 20)
        c.lineWidth = 1.6
        c.strokeStyle = ink
        c.lineCap = "round"
        c.lineJoin = "round"
        c.beginPath()
        switch (symbol) {
        case "settings":
            c.moveTo(3, 6); c.lineTo(6, 6)
            c.moveTo(10, 6); c.lineTo(17, 6)
            c.moveTo(10, 6); c.arc(8, 6, 2, 0, 2 * Math.PI)
            c.moveTo(3, 14); c.lineTo(10, 14)
            c.moveTo(14, 14); c.lineTo(17, 14)
            c.moveTo(14, 14); c.arc(12, 14, 2, 0, 2 * Math.PI)
            break
        case "attach":
            c.moveTo(8, 12); c.lineTo(13, 7)
            c.bezierCurveTo(15, 5, 18, 8, 16, 10)
            c.lineTo(9, 17); c.bezierCurveTo(5, 21, -1, 15, 3, 11)
            c.lineTo(11, 3); c.bezierCurveTo(16, -2, 23, 5, 18, 10)
            c.lineTo(11, 17)
            break
        case "chat":
            c.moveTo(5, 14); c.lineTo(3, 14); c.lineTo(3, 3)
            c.lineTo(17, 3); c.lineTo(17, 14); c.lineTo(10, 14)
            c.lineTo(5, 18); c.closePath()
            c.moveTo(7, 7); c.lineTo(13, 7)
            c.moveTo(7, 10); c.lineTo(10, 10)
            break
        case "stop":
            c.roundedRect(4, 4, 12, 12, 2, 2)
            break
        case "downSplit":
            c.roundedRect(2, 3, 16, 14, 2, 2)
            c.moveTo(2, 10); c.lineTo(18, 10)
            break
        case "zoom":
        case "restore":
            if (symbol === "restore") {
                c.moveTo(2, 12); c.lineTo(8, 12); c.lineTo(8, 18)
                c.moveTo(12, 2); c.lineTo(12, 8); c.lineTo(18, 8)
            } else {
                c.moveTo(3, 11); c.lineTo(3, 17); c.lineTo(9, 17)
                c.moveTo(11, 3); c.lineTo(17, 3); c.lineTo(17, 9)
            }
            c.moveTo(3, 17); c.lineTo(8, 12)
            c.moveTo(12, 8); c.lineTo(17, 3)
            break
        case "command":
            c.arc(4.5, 4.5, 2.5, Math.PI / 2, 2 * Math.PI)
            c.arc(4.5, 15.5, 2.5, 0, 1.5 * Math.PI)
            c.arc(15.5, 15.5, 2.5, -Math.PI / 2, Math.PI)
            c.arc(15.5, 4.5, 2.5, Math.PI, 2.5 * Math.PI)
            c.closePath()
            break
        case "computer":
            c.roundedRect(3, 3, 14, 11, 1, 1)
            c.moveTo(1, 16); c.lineTo(19, 16)
            break
        case "folder":
            c.moveTo(2, 6); c.lineTo(2, 4); c.lineTo(8, 4); c.lineTo(10, 6)
            c.lineTo(18, 6); c.lineTo(18, 16); c.lineTo(2, 16); c.closePath()
            c.moveTo(2, 8); c.lineTo(18, 8)
            break
        case "file":
            c.moveTo(4, 2); c.lineTo(11, 2); c.lineTo(16, 7); c.lineTo(16, 18)
            c.lineTo(4, 18); c.closePath()
            c.moveTo(11, 2); c.lineTo(11, 7); c.lineTo(16, 7)
            c.moveTo(7, 11); c.lineTo(13, 11)
            break
        case "up":
            c.moveTo(4, 9); c.lineTo(10, 3); c.lineTo(16, 9)
            c.moveTo(10, 3); c.lineTo(10, 17)
            break
        case "refresh":
            c.arc(10, 10, 7, 0.2, 5.7)
            c.lineTo(16, 2); c.moveTo(16, 6); c.lineTo(12, 6)
            break
        case "copy":
            c.roundedRect(7, 7, 10, 11, 1, 1)
            c.moveTo(4, 13); c.lineTo(3, 13); c.lineTo(3, 2)
            c.lineTo(13, 2); c.lineTo(13, 4)
            break
        case "worlds":
            c.translate(10, 10)
            c.rotate(-Math.PI / 4)
            c.ellipse(-9, -4, 18, 8)
            c.stroke()
            c.beginPath()
            c.ellipse(-4, -9, 8, 18)
            break
        case "window":
        case "split":
        case "sidebar":
            c.roundedRect(2, 3, 16, 14, 2, 2)
            if (symbol === "window") {
                c.moveTo(2, 7); c.lineTo(18, 7)
            } else {
                const x = symbol === "split" ? 10 : 7
                c.moveTo(x, 3); c.lineTo(x, 17)
            }
            break
        case "terminal":
            c.moveTo(3, 5); c.lineTo(8, 10); c.lineTo(3, 15)
            c.moveTo(10, 15); c.lineTo(17, 15)
            break
        case "close":
            c.moveTo(5, 5); c.lineTo(15, 15)
            c.moveTo(5, 15); c.lineTo(15, 5)
            break
        case "plus":
            c.moveTo(10, 3); c.lineTo(10, 17)
            c.moveTo(3, 10); c.lineTo(17, 10)
            break
        case "reply":
            c.moveTo(16, 5); c.lineTo(16, 12); c.lineTo(4, 12)
            c.moveTo(8, 8); c.lineTo(4, 12); c.lineTo(8, 16)
            break
        }
        c.stroke()
    }
}
