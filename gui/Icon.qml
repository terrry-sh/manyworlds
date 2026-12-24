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
