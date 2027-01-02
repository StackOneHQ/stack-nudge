import QtQuick

// A short list over the page, driven by the same keys as any other list.
Rectangle {
    id: menu

    required property var controller

    width: Math.min(parent.width - 20, 520)
    height: Math.min(parent.height - 12, heading.height + Math.max(1, list.count) * 28 + 20)
    radius: 8
    color: "#2b2b2b"
    border.color: "#4a4a4a"

    // Keeps clicks from reaching the page behind.
    MouseArea { anchors.fill: parent; onWheel: {} }

    PanelText {
        id: heading
        text: menu.controller.menuTitle
        color: "#909090"
        font.pixelSize: 12
        height: 20
        anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 8 }
    }
    ListView {
        id: list
        anchors { fill: parent; topMargin: 30; bottomMargin: 6; leftMargin: 6; rightMargin: 6 }
        clip: true
        model: menu.controller.menuItems
        currentIndex: menu.controller.menuIndex
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            id: item
            required property int index
            required property var modelData
            width: ListView.view.width
            height: 28
            radius: 5
            color: ListView.isCurrentItem ? Theme.selection : hover.hovered ? "#353535" : "transparent"
            PanelText {
                id: name
                text: item.modelData.label
                width: Math.min(implicitWidth, item.width * 0.4)
                font.weight: Font.DemiBold
                anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
            }
            PanelText {
                text: item.modelData.detail
                color: "#a0a0a0"
                font.pixelSize: 12
                anchors { left: name.right; leftMargin: 10; right: age.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            }
            PanelText {
                id: age
                text: item.modelData.note
                color: "#808080"
                font.pixelSize: 12
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            }
            HoverHandler { id: hover }
            TapHandler { onTapped: menu.controller.clickMenu(item.index) }
        }
    }
    PanelText {
        visible: list.count === 0
        anchors { left: parent.left; leftMargin: 14; top: heading.bottom; topMargin: 5 }
        text: menu.controller.menuNote
        color: "#808080"
    }
}
