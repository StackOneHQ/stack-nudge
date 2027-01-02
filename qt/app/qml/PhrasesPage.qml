import QtQuick

// What's said aloud, and a field for adding to it.
Item {
    id: page

    required property var controller
    readonly property bool typing: controller.field === "phrase"

    ListView {
        id: list
        anchors { top: parent.top; left: parent.left; right: parent.right; bottom: entry.top; bottomMargin: 5 }
        clip: true
        model: page.controller.phrases
        currentIndex: page.controller.phraseIndex
        // A new list resets it, so put it back where the keyboard is.
        onModelChanged: currentIndex = Qt.binding(() => page.controller.phraseIndex)
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: row
            required property int index
            required property var modelData
            readonly property int headingHeight: modelData.heading ? 24 : 0
            width: ListView.view.width
            height: headingHeight + 27

            PanelText {
                visible: row.headingHeight > 0
                text: row.modelData.heading
                color: "#808080"
                font { pixelSize: 11; weight: Font.DemiBold }
                x: 12
                y: 6
            }
            Rectangle {
                y: row.headingHeight
                width: parent.width
                height: 27
                radius: 6
                color: row.ListView.isCurrentItem ? Theme.selection : hover.hovered ? "#282828" : "transparent"
                PanelText {
                    text: row.modelData.own ? "\u25C6" : row.modelData.off ? "\u25CB" : "\u2713"
                    color: row.modelData.off ? "#707070" : "#6ba6f0"
                    font { family: "Segoe UI Symbol"; pixelSize: 11 }
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                }
                PanelText {
                    text: row.modelData.phrase
                    color: row.modelData.off ? "#707070" : "#e0e0e0"
                    font.strikeout: row.modelData.off
                    anchors { left: parent.left; leftMargin: 36; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                }
                HoverHandler { id: hover }
                TapHandler { onTapped: page.controller.clickRow(row.index) }
            }
        }
    }

    Rectangle {
        id: entry
        width: parent.width
        height: 30
        radius: 6
        color: "#2a2a2a"
        border.color: page.typing ? "#3b6fd0" : "#383838"
        anchors.bottom: parent.bottom
        PanelText {
            visible: !input.text
            text: page.controller.phraseHelp
            color: "#808080"
            anchors { left: parent.left; leftMargin: 10; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
        }
        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            verticalAlignment: TextInput.AlignVCenter
            color: "#f0f0f0"
            selectionColor: "#3b6fd0"
            font { family: "Segoe UI"; pixelSize: 13 }
            clip: true
            focus: page.typing
            readOnly: !page.typing
            onTextEdited: page.controller.fieldText = text
            Connections {
                target: page.controller
                enabled: page.visible
                function onFieldTextChanged() {
                    if (input.text !== page.controller.fieldText)
                        input.text = page.controller.fieldText
                }
            }
        }
    }
}
