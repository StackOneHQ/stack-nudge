import QtQuick

// One agent's tokens over the last hours, a bar for each slice of time.
Item {
    id: page

    required property var controller
    readonly property var graph: controller.graph
    property int hovered: -1

    PanelText {
        id: title
        text: page.graph.title
        font { pixelSize: 14; weight: Font.DemiBold }
        anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 8 }
    }
    PanelText {
        text: page.graph.metric + "  \u00B7  last " + page.graph.hours + "h"
        color: "#a0a0a0"
        font.pixelSize: 12
        anchors { left: title.right; leftMargin: 10; baseline: title.baseline }
    }
    PanelText {
        // What's under the pointer, otherwise the whole window.
        text: page.hovered >= 0 ? page.graph.bars[page.hovered].label : page.graph.total + " in all"
        color: "#d0d0d0"
        font.pixelSize: 12
        anchors { right: parent.right; rightMargin: 14; baseline: title.baseline }
    }

    Item {
        id: plot
        visible: page.graph.peak > 0
        anchors { fill: parent; leftMargin: 14; rightMargin: 14; topMargin: 50; bottomMargin: 26 }
        readonly property real slot: width / Math.max(1, page.graph.bars.length)

        Repeater {
            model: [0, 0.5, 1]
            Rectangle {
                required property real modelData
                width: plot.width
                height: 1
                y: Math.round(plot.height * modelData)
                color: modelData === 1 ? "#4a4a4a" : "#2c2c2c"
            }
        }
        PanelText {
            text: page.graph.peakLabel
            color: "#808080"
            font.pixelSize: 11
            anchors { left: parent.left; bottom: parent.top; bottomMargin: 2 }
        }
        Repeater {
            model: page.graph.bars
            Rectangle {
                required property int index
                required property var modelData
                x: index * plot.slot + 1
                width: plot.slot - 2
                // Anything at all stays visible beside a tall peak.
                height: modelData.value > 0 ? Math.max(2, plot.height * modelData.value / page.graph.peak) : 0
                y: plot.height - height
                topLeftRadius: 2
                topRightRadius: 2
                color: index === page.hovered ? "#86b6ef" : "#3987e5"
            }
        }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: mouse => page.hovered = Math.max(0, Math.min(page.graph.bars.length - 1, Math.floor(mouse.x / plot.slot)))
            onExited: page.hovered = -1
        }
        Repeater {
            model: page.graph.ticks
            PanelText {
                required property var modelData
                text: modelData.label
                color: "#808080"
                font.pixelSize: 11
                x: Math.max(0, Math.min(plot.width - implicitWidth, modelData.at * plot.width - implicitWidth / 2))
                y: plot.height + 5
            }
        }
    }
    PanelText {
        visible: !plot.visible
        anchors.centerIn: parent
        text: page.graph.note
        color: "#808080"
    }
}
