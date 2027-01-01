import QtQuick
import QtQuick.Window

// The floating pill: how much of the limits is used, and who's running. Shown
// while the panel isn't. It never takes the keyboard.
Window {
    id: widget

    required property var controller
    readonly property var state: controller.widget
    readonly property bool full: state.full
    readonly property color edge: state.waiting > 0 ? "#f0994a" : ringColor(state.shortUsed)

    function ringColor(used) {
        return used >= 0.9 ? "#f0616d" : used >= 0.75 ? "#f0994a" : "#3987e5"
    }

    width: full ? 290 : 132
    height: 54
    color: "transparent"
    title: "StackNudge widget"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus

    Rectangle {
        anchors { fill: parent; margins: 1 }
        radius: height / 2
        color: "#1e1e1e"
        border { width: 1; color: Qt.alpha(widget.edge, 0.7) }

        // Two rings: the limit that fills first inside, the longer one outside.
        Canvas {
            id: rings
            property real inner: widget.state.shortUsed
            property real outer: widget.state.longUsed
            width: 42
            height: 42
            anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
            onInnerChanged: requestPaint()
            onOuterChanged: requestPaint()
            onPaint: {
                const context = getContext("2d")
                context.reset()
                const ring = (used, radius, width) => {
                    context.lineWidth = width
                    context.strokeStyle = "#3a3a3a"
                    context.beginPath()
                    context.arc(21, 21, radius, 0, 2 * Math.PI)
                    context.stroke()
                    if (used <= 0)
                        return
                    context.strokeStyle = widget.ringColor(used)
                    context.beginPath()
                    context.arc(21, 21, radius, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(1, used))
                    context.stroke()
                }
                ring(inner, outer < 0 ? 18 : 15, 4)
                if (outer >= 0)
                    ring(outer, 19.5, 2)
            }
            PanelText {
                anchors.centerIn: parent
                text: widget.state.shortLabel
                font { pixelSize: 11; weight: Font.DemiBold }
            }
        }
        Column {
            id: limits
            anchors { left: rings.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
            PanelText { text: widget.state.longLabel; color: "#c0c0c0"; font.pixelSize: 11 }
            PanelText { visible: text !== ""; text: widget.state.reset; color: "#808080"; font.pixelSize: 11 }
        }
        Rectangle {
            id: divider
            visible: widget.full
            width: 1
            height: 22
            color: "#3a3a3a"
            anchors { left: rings.right; leftMargin: 66; verticalCenter: parent.verticalCenter }
        }
        PanelText {
            id: headline
            // Everyone running gets a turn.
            property int turn: 0
            visible: widget.full
            text: widget.state.waiting > 0 ? (widget.state.waiting === 1 ? "1 prompt waiting" : widget.state.waiting + " prompts waiting")
                : widget.state.names.length ? widget.state.names[turn % widget.state.names.length] : "watching"
            color: widget.state.waiting > 0 ? "#f0994a" : widget.state.names.length ? "#f0f0f0" : "#808080"
            font { pixelSize: 12; weight: Font.Medium }
            anchors { left: divider.right; leftMargin: 10; right: side.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            Timer {
                interval: 5000
                repeat: true
                running: widget.visible && widget.full && widget.state.names.length > 1
                onTriggered: ++headline.turn
            }
        }
        Row {
            id: side
            spacing: 6
            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
            PanelText { visible: widget.state.muted; text: "muted"; color: "#808080"; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
            Rectangle {
                visible: widget.full && widget.state.names.length > 0
                width: 7
                height: 7
                radius: 4
                color: widget.state.busy ? "#e0b040" : "#5ac85a"
                anchors.verticalCenter: parent.verticalCenter
            }
            PanelText {
                visible: widget.full && widget.state.names.length > 0
                text: widget.state.names.length
                font { pixelSize: 12; weight: Font.DemiBold }
            }
        }
    }

    TapHandler { onTapped: widget.controller.openFromWidget() }
    DragHandler {
        target: null
        onActiveChanged: active ? widget.controller.grabWidget() : widget.controller.dropWidget()
        onActiveTranslationChanged: if (active) widget.controller.dragWidget()
    }
}
