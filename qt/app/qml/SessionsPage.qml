import QtQuick

Item {
    id: page

    required property var controller

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        model: page.controller.sessions
        currentIndex: page.controller.sessions.selectedIndex
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        spacing: 2
        delegate: Item {
            id: row
            required property int index
            required property string name
            required property string agent
            required property string place
            required property string path
            required property string activity
            required property string status
            required property string context
            required property bool muted
            required property bool faded
            readonly property bool selected: ListView.isCurrentItem
            readonly property bool renaming: selected && page.controller.field === "rename"

            width: ListView.view.width
            height: context ? 66 : 49
            opacity: faded ? 0.6 : 1

            Rectangle {
                anchors.fill: parent
                radius: 6
                color: row.selected ? Theme.selection : hover.hovered ? "#282828" : "transparent"
            }
            Rectangle {
                id: dot
                width: 10
                height: 10
                radius: 5
                color: row.activity === "stalled" ? "#f0994a" : row.activity === "busy" ? "#e8c24a" : row.activity === "idle" ? "#5ac85a" : "transparent"
                border.color: row.activity === "off" ? "#909090" : color
                anchors { left: parent.left; leftMargin: 17; verticalCenter: title.verticalCenter }
            }
            PanelText {
                id: title
                visible: !row.renaming
                text: row.name
                width: Math.min(implicitWidth, row.width - 300)
                font.weight: Font.DemiBold
                anchors { left: parent.left; leftMargin: 42; top: parent.top; topMargin: 7 }
            }
            Rectangle {
                id: editor
                visible: row.renaming
                width: 260
                height: 22
                radius: 4
                color: "#3a4a78"
                anchors { left: title.left; leftMargin: -6; verticalCenter: title.verticalCenter }
                TextInput {
                    id: input
                    anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: "#f0f0f0"
                    selectionColor: "#6d8fe0"
                    font: title.font
                    clip: true
                    onTextEdited: page.controller.fieldText = text
                }
            }
            onRenamingChanged: {
                if (!renaming)
                    return
                input.text = page.controller.fieldText
                input.forceActiveFocus()
                input.selectAll()
            }
            Row {
                spacing: 8
                anchors { left: row.renaming ? editor.right : title.right; leftMargin: 8; verticalCenter: title.verticalCenter }
                Rectangle {
                    width: tag.implicitWidth + 12
                    height: 16
                    radius: 8
                    color: "#383838"
                    PanelText { id: tag; anchors.centerIn: parent; text: row.agent; color: "#b0b0b0"; font.pixelSize: 11 }
                }
                PanelText { visible: row.muted; text: "muted"; color: "#f0994a"; font.pixelSize: 11 }
            }
            PanelText {
                id: status
                text: row.status
                color: row.activity === "stalled" ? "#f0994a" : "#808080"
                font.pixelSize: 12
                anchors { right: parent.right; rightMargin: 12; baseline: title.baseline }
            }
            PanelText {
                id: where
                text: row.place + "  \u00B7  " + row.path
                color: "#909090"
                elide: Text.ElideMiddle
                font.pixelSize: 12
                anchors { left: title.left; right: status.right; top: title.bottom; topMargin: 2 }
            }
            PanelText {
                text: row.context
                color: "#808080"
                font.pixelSize: 12
                anchors { left: title.left; top: where.bottom; topMargin: 1 }
            }
            HoverHandler { id: hover }
            TapHandler { onTapped: page.controller.clickRow(row.index) }
        }
    }
    PanelText {
        visible: list.count === 0
        anchors.centerIn: parent
        text: page.controller.sessions.scanned ? "No agents running. Press T to start one." : "Looking for agents\u2026"
        color: "#808080"
        font.pixelSize: 14
    }
}
