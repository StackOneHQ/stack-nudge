import QtQuick

Flickable {
    id: page

    required property var controller

    clip: true
    contentHeight: cards.height + 12
    boundsBehavior: Flickable.StopAtBounds

    Connections {
        target: page.controller
        function onScrollPage(delta, edge) {
            if (!page.visible)
                return
            const bottom = Math.max(0, page.contentHeight - page.height)
            page.contentY = edge < 0 ? 0 : edge > 0 ? bottom : Math.max(0, Math.min(bottom, page.contentY + delta * 40))
        }
    }

    Column {
        id: cards
        x: 14
        y: 8
        width: page.width - 28
        spacing: 16

        Repeater {
            model: page.controller.usage
            Column {
                id: card
                required property var modelData
                width: cards.width
                spacing: 9

                Item {
                    width: parent.width
                    height: 20
                    PanelText {
                        id: title
                        text: card.modelData.title
                        font { pixelSize: 14; weight: Font.DemiBold }
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Rectangle {
                        id: plan
                        visible: card.modelData.plan !== ""
                        width: visible ? planText.implicitWidth + 12 : 0
                        height: 17
                        radius: 8
                        color: "#383838"
                        anchors { left: title.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                        PanelText { id: planText; anchors.centerIn: parent; text: card.modelData.plan; color: "#b0b0b0"; font.pixelSize: 11 }
                    }
                    PanelText {
                        text: card.modelData.account
                        color: "#808080"
                        font.pixelSize: 12
                        anchors { left: plan.right; leftMargin: 8; right: age.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    }
                    PanelText {
                        id: age
                        text: card.modelData.age
                        color: "#808080"
                        font.pixelSize: 12
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    }
                }
                PanelText {
                    visible: card.modelData.problem !== ""
                    width: parent.width
                    text: card.modelData.problem
                    color: "#f0994a"
                }
                Repeater {
                    model: card.modelData.tiers
                    Column {
                        id: tier
                        required property var modelData
                        width: card.width
                        spacing: 3
                        Item {
                            width: parent.width
                            height: 17
                            PanelText { text: tier.modelData.name; color: "#d0d0d0" }
                            PanelText { text: tier.modelData.label; anchors.right: parent.right }
                        }
                        // The pale bar is the time gone, the solid one what's used.
                        Rectangle {
                            width: parent.width
                            height: 8
                            radius: 4
                            color: "#303030"
                            Rectangle {
                                visible: tier.modelData.elapsed > 0
                                width: parent.width * Math.max(0, tier.modelData.elapsed)
                                height: parent.height
                                radius: 4
                                color: "#4c4c4c"
                            }
                            Rectangle {
                                y: 2
                                x: 2
                                width: Math.max(tier.modelData.used > 0 ? 4 : 0, (parent.width - 4) * Math.min(1, tier.modelData.used))
                                height: 4
                                radius: 2
                                color: tier.modelData.used >= 0.8 ? "#e0485a" : tier.modelData.used >= 0.5 ? "#e8c24a" : "#5ac85a"
                            }
                        }
                        PanelText {
                            visible: text !== ""
                            width: parent.width
                            text: tier.modelData.note
                            color: "#808080"
                            font.pixelSize: 12
                        }
                    }
                }
            }
        }
    }
    PanelText {
        visible: page.controller.usage.length === 0
        width: page.width - 80
        x: 40
        y: page.height / 2 - height / 2
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        text: page.controller.usageNote
        color: "#808080"
    }
}
