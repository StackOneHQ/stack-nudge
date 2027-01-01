import QtQuick

Item {
    id: row

    required property int index
    required property string kind
    required property string title
    required property string message
    required property string project
    required property string age
    property bool blocking: false
    required property bool question
    property bool unread: false
    property bool snoozed: false
    property bool selected: false

    signal activated()

    readonly property bool asks: kind === "permission" || question

    height: 49
    opacity: snoozed ? 0.5 : 1

    Rectangle {
        anchors.fill: parent
        radius: 6
        color: row.selected ? "#22325a" : hover.hovered ? "#282828" : "transparent"
    }
    Rectangle {
        visible: row.unread
        width: 3
        radius: 1
        color: row.blocking ? "#e0485a" : "#3b82e0"
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 1 }
    }
    Rectangle {
        id: icon
        width: 16
        height: 16
        radius: 8
        color: row.asks ? "#f0994a" : "#5ac85a"
        anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 8 }
        Text {
            anchors.centerIn: parent
            text: row.asks ? "?" : "\u2713"
            color: "#1e1e1e"
            font { family: "Segoe UI Symbol"; pixelSize: 11; bold: true }
        }
    }
    Text {
        id: heading
        text: row.title
        textFormat: Text.PlainText
        color: "#f0f0f0"
        font { family: "Segoe UI"; pixelSize: 13; weight: row.unread ? Font.DemiBold : Font.Normal }
        anchors { left: icon.right; leftMargin: 12; verticalCenter: icon.verticalCenter }
    }
    Text {
        text: row.project ? "\u00B7  " + row.project : ""
        textFormat: Text.PlainText
        color: "#808080"
        elide: Text.ElideRight
        font { family: "Segoe UI"; pixelSize: 12 }
        anchors { left: heading.right; leftMargin: 8; right: age.left; rightMargin: 8; baseline: heading.baseline }
    }
    Text {
        id: age
        text: row.snoozed ? "snoozed" : row.age
        color: "#707070"
        font { family: "Segoe UI"; pixelSize: 12 }
        anchors { right: parent.right; rightMargin: 12; baseline: heading.baseline }
    }
    // An agent chooses this text, so it must never be read as markup.
    Text {
        text: row.message
        textFormat: Text.PlainText
        maximumLineCount: 1
        elide: Text.ElideRight
        color: "#a8a8a8"
        font { family: "Segoe UI"; pixelSize: 13 }
        anchors { left: heading.left; right: age.right; top: heading.bottom; topMargin: 2 }
    }
    HoverHandler { id: hover }
    TapHandler { onTapped: row.activated() }
}
