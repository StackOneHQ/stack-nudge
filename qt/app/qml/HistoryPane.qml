import QtQuick

Item {
    id: pane

    required property var controller
    readonly property bool searching: controller.field === "filter"

    Rectangle {
        id: search
        width: parent.width
        height: 30
        radius: 6
        color: "#2a2a2a"
        border.color: pane.searching ? "#3b6fd0" : "#383838"
        PanelText {
            visible: !input.text
            text: "Search " + pane.controller.history.total + (pane.controller.history.total === 1 ? " event" : " events")
            color: "#808080"
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
        }
        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            verticalAlignment: TextInput.AlignVCenter
            color: "#f0f0f0"
            selectionColor: "#3b6fd0"
            font { family: "Segoe UI"; pixelSize: 13 }
            clip: true
            focus: pane.searching
            readOnly: !pane.searching
            onTextEdited: pane.controller.fieldText = text
            Connections {
                target: pane.controller
                function onFieldTextChanged() {
                    if (input.text !== pane.controller.fieldText)
                        input.text = pane.controller.fieldText
                }
            }
        }
    }

    ListView {
        id: list
        anchors { top: search.bottom; topMargin: 4; left: parent.left; right: parent.right; bottom: parent.bottom }
        clip: true
        model: pane.controller.history
        currentIndex: pane.controller.history.selectedIndex
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: EventRow {
            width: ListView.view.width
            selected: ListView.isCurrentItem
            onActivated: pane.controller.clickRow(index)
        }
    }
    PanelText {
        visible: list.count === 0
        anchors.centerIn: list
        text: pane.controller.history.total ? "No matches" : "No history yet"
        color: "#808080"
    }
}
