import QtQuick

// Each ticket, or repo where there's none, with its branches under it.
Item {
    id: page

    required property var controller

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        model: page.controller.tickets
        currentIndex: page.controller.ticketIndex
        // A new list resets it, so put it back where the keyboard is.
        onModelChanged: currentIndex = Qt.binding(() => page.controller.ticketIndex)
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: row
            required property int index
            required property var modelData
            readonly property bool branch: modelData.branch
            width: ListView.view.width
            height: branch ? 24 : 44

            Rectangle {
                anchors.fill: parent
                radius: 6
                color: row.ListView.isCurrentItem ? Theme.selection : hover.hovered ? "#282828" : "transparent"
            }
            PanelText {
                id: title
                text: row.modelData.label
                color: row.branch ? "#c0c0c0" : "#f0f0f0"
                elide: Text.ElideMiddle
                font { pixelSize: row.branch ? 12 : 13; weight: row.branch ? Font.Normal : Font.DemiBold }
                width: Math.min(implicitWidth, row.width - x - side.width - (row.branch ? detail.implicitWidth + 24 : 20))
                anchors { left: parent.left; leftMargin: row.branch ? 28 : 12; top: parent.top; topMargin: row.branch ? 4 : 5 }
            }
            PanelText {
                id: detail
                text: row.modelData.detail
                color: "#808080"
                font.pixelSize: 12
                x: row.branch ? side.x - implicitWidth - 12 : 12
                width: row.branch ? implicitWidth : row.width - 24
                anchors { top: parent.top; topMargin: row.branch ? 4 : 23 }
            }
            Row {
                id: side
                spacing: 6
                anchors { right: parent.right; rightMargin: 12; verticalCenter: title.verticalCenter }
                Rectangle {
                    visible: row.modelData.color !== ""
                    width: 7
                    height: 7
                    radius: 4
                    color: visible ? row.modelData.color : "transparent"
                    anchors.verticalCenter: parent.verticalCenter
                }
                PanelText { text: row.modelData.status; color: "#b0b0b0"; font.pixelSize: 12 }
            }
            HoverHandler { id: hover }
            TapHandler { onTapped: page.controller.clickRow(row.index) }
        }
    }
    PanelText {
        visible: list.count === 0
        anchors.centerIn: parent
        text: page.controller.outcomes.hidden ? "Everything here has shipped" : "No finished turns in a git repo yet"
        color: "#808080"
    }
}
