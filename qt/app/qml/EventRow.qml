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
    // Where it's from and what about, when it isn't an agent's.
    required property string source
    required property string tag
    required property string severity
    property bool unread: false
    property bool snoozed: false
    property bool shown: true
    property bool selected: false

    property var members: []
    property bool expanded: false

    signal activated()
    signal commentActivated(int comment)

    readonly property bool asks: kind === "permission" || question
    readonly property string glyph: source === "" ? (asks ? "?" : "\u2713")
        : ({ "review": "\u275D", "review-request": "?", "ci": "\u2699", "ready": "\u2713" })[tag] ?? "\u2022"
    readonly property color shade: source === "" ? (asks ? "#f0994a" : "#5ac85a")
        : severity === "alert" ? "#f0616d" : severity === "action" ? "#f0994a" : "#8a8f98"

    visible: shown
    height: shown ? 49 + (expanded ? comments.height + 5 : 0) : 0
    opacity: snoozed ? 0.5 : 1

    Rectangle {
        anchors.fill: parent
        radius: 6
        color: row.selected ? Theme.selection : hover.hovered ? "#282828" : "transparent"
    }
    Rectangle {
        visible: row.unread
        width: 3
        radius: 1
        color: row.blocking ? "#e0485a" : Theme.accent
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 1 }
    }
    Rectangle {
        id: icon
        width: 16
        height: 16
        radius: 8
        color: row.shade
        anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 8 }
        Text {
            anchors.centerIn: parent
            text: row.glyph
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
    Column {
        id: comments
        visible: row.expanded
        anchors { left: heading.left; right: parent.right; rightMargin: 6; top: parent.top; topMargin: 49 }
        Repeater {
            model: row.expanded ? row.members : []
            Rectangle {
                id: comment
                required property int index
                required property var modelData
                width: comments.width
                height: 21
                radius: 4
                color: over.hovered && modelData.url ? "#30ffffff" : "transparent"
                PanelText {
                    id: who
                    text: comment.modelData.title
                    color: "#c0c0c0"
                    font.pixelSize: 12
                    anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                }
                PanelText {
                    text: comment.modelData.message
                    color: "#909090"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    anchors { left: who.right; leftMargin: 8; right: parent.right; rightMargin: 6; baseline: who.baseline }
                }
                HoverHandler { id: over }
                TapHandler {
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: row.commentActivated(comment.index)
                }
            }
        }
    }
    HoverHandler { id: hover }
    // Its own part only: the comments under it open their own threads.
    Item {
        width: parent.width
        height: 49
        TapHandler { onTapped: row.activated() }
    }
}
