import QtQuick

// A chip for each kind of event there is. F moves the keyboard here.
Flickable {
    id: chips

    required property var controller

    height: 26
    contentWidth: row.width
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    readonly property int focusedIndex: controller.filterIndex
    onFocusedIndexChanged: Qt.callLater(reveal)

    // Later, as a change to the filter makes the chips anew.
    function reveal() {
        const chip = repeater.itemAt(focusedIndex)
        if (chip)
            contentX = Math.max(0, Math.min(chip.x, Math.max(contentX, chip.x + chip.width - width)))
    }

    Row {
        id: row
        spacing: 6
        leftPadding: 10
        rightPadding: 10
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
            id: repeater
            model: chips.controller.filterChips
            Rectangle {
                id: chip
                required property int index
                required property var modelData
                readonly property bool focused: index === chips.focusedIndex
                width: label.implicitWidth + 16
                height: 19
                radius: 10
                color: modelData.on ? "#383838" : "transparent"
                border { width: focused ? 2 : 1; color: focused ? Theme.accent : modelData.on ? "#4a4a4a" : "#383838" }
                PanelText {
                    id: label
                    anchors.centerIn: parent
                    text: chip.modelData.label + (chip.modelData.unread ? "  " + chip.modelData.unread : "")
                    color: chip.modelData.on ? "#e0e0e0" : "#808080"
                    font.pixelSize: 11
                }
                TapHandler {
                    acceptedModifiers: Qt.NoModifier
                    onTapped: chips.controller.clickChip(chip.index, false)
                }
                TapHandler {
                    acceptedModifiers: Qt.ControlModifier
                    onTapped: chips.controller.clickChip(chip.index, true)
                }
            }
        }
        KeyHint { label: ""; key: "F"; opacity: 0.6; anchors.verticalCenter: parent.verticalCenter }
    }
}
