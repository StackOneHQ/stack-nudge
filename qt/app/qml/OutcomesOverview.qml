import QtQuick

// How much of what the agents did has shipped.
Flickable {
    id: page

    required property var controller
    readonly property var data_: controller.outcomes
    readonly property var colors: ["#199e70", "#3987e5", "#d95926"]

    clip: true
    contentHeight: sections.height + 16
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
        id: sections
        visible: page.data_.sessions > 0
        x: 14
        y: 8
        width: page.width - 28
        spacing: 9

        Item {
            width: parent.width
            height: 26
            PanelText { id: share; text: page.data_.shipped + " shipped"; font { pixelSize: 20; weight: Font.DemiBold } }
            PanelText {
                text: page.data_.total
                color: "#a0a0a0"
                anchors { left: share.right; leftMargin: 10; baseline: share.baseline }
            }
            PanelText {
                text: page.data_.window
                color: "#a0a0a0"
                font.pixelSize: 12
                anchors { right: parent.right; baseline: share.baseline }
            }
        }
        Row {
            id: bar
            width: parent.width
            height: 12
            spacing: 2
            Repeater {
                model: page.data_.buckets
                Rectangle {
                    required property var modelData
                    width: Math.max(3, (bar.width - 2 * (page.data_.buckets.length - 1)) * modelData.part)
                    height: bar.height
                    radius: 3
                    color: page.colors[modelData.kind]
                }
            }
        }
        Row {
            spacing: 18
            Repeater {
                model: page.data_.buckets
                Row {
                    id: key
                    required property var modelData
                    spacing: 6
                    Rectangle { width: 8; height: 8; radius: 4; color: page.colors[key.modelData.kind]; anchors.verticalCenter: parent.verticalCenter }
                    PanelText { text: key.modelData.label; font.pixelSize: 12 }
                    PanelText { text: key.modelData.value; color: "#909090"; font.pixelSize: 12 }
                }
            }
        }
        Repeater {
            model: page.data_.sections
            Column {
                id: section
                required property var modelData
                width: sections.width
                spacing: 3
                topPadding: 3
                PanelText { text: section.modelData.title; color: "#808080"; font.pixelSize: 12 }
                Repeater {
                    model: section.modelData.rows
                    Item {
                        id: row
                        required property var modelData
                        width: section.width
                        height: 20
                        Rectangle {
                            id: dot
                            visible: row.modelData.kind >= 0
                            width: visible ? 8 : 0
                            height: 8
                            radius: 4
                            color: page.colors[Math.max(0, row.modelData.kind)]
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        PanelText {
                            text: row.modelData.label
                            anchors { left: dot.right; leftMargin: dot.visible ? 8 : 0; right: note.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        }
                        PanelText {
                            id: note
                            text: row.modelData.note
                            color: "#909090"
                            font.pixelSize: 12
                            anchors { right: value.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        }
                        PanelText {
                            id: value
                            text: row.modelData.value
                            width: 52
                            horizontalAlignment: Text.AlignRight
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        }
                    }
                }
            }
        }
    }
    PanelText {
        visible: !sections.visible
        width: page.width - 80
        x: 40
        y: page.height / 2 - height / 2
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        text: page.data_.note
        color: "#808080"
    }
}
