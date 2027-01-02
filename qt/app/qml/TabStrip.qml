import QtQuick

Row {
    id: strip

    required property var controller

    spacing: 2

    Repeater {
        model: strip.controller.tabs
        Rectangle {
            id: tab
            required property int index
            required property string modelData
            readonly property bool current: index === strip.controller.tab
            readonly property int badge: index === 0 ? strip.controller.store.pendingCount
                                       : index === 1 ? strip.controller.sessions.liveCount
                                       : index === strip.controller.tabs.length - 1 && strip.controller.updateAvailable ? 1 : 0
            width: content.width + 20
            height: 26
            radius: 6
            color: current ? "#3a3a3a" : hover.hovered ? "#2a2a2a" : "transparent"
            Row {
                id: content
                anchors.centerIn: parent
                spacing: 6
                PanelText {
                    text: tab.modelData
                    color: tab.current ? "#f0f0f0" : "#a0a0a0"
                    font.weight: tab.current ? Font.DemiBold : Font.Normal
                    anchors.verticalCenter: parent.verticalCenter
                }
                Rectangle {
                    visible: tab.badge > 0
                    width: Math.max(height, count.implicitWidth + 10)
                    height: 16
                    radius: 8
                    color: tab.index === 0 ? "#3d4f7a" : "#4a4a4a"
                    anchors.verticalCenter: parent.verticalCenter
                    PanelText {
                        id: count
                        anchors.centerIn: parent
                        text: tab.badge
                        font { pixelSize: 11; weight: Font.DemiBold }
                    }
                }
            }
            HoverHandler { id: hover }
            TapHandler { onTapped: strip.controller.openTab(tab.index) }
        }
    }
}
