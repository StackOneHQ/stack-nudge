import QtQuick

// A hint stays in place and dims when its key has nothing to act on.
Row {
    id: hint

    property string label
    property string key
    property bool available: true

    spacing: 5
    opacity: available ? 1 : 0.35

    Text {
        text: hint.label
        color: "#c8c8c8"
        font { family: "Segoe UI"; pixelSize: 12 }
        anchors.verticalCenter: parent.verticalCenter
    }
    Rectangle {
        width: Math.max(20, cap.implicitWidth + 10)
        height: 19
        radius: 4
        color: "#383838"
        border.color: "#4a4a4a"
        Text {
            id: cap
            anchors.centerIn: parent
            text: hint.key
            color: "#e0e0e0"
            font { family: "Segoe UI Symbol"; pixelSize: 11 }
        }
    }
}
