import QtQuick

// Your open pull requests, then the ones waiting on your review.
Item {
    id: page

    required property var controller

    function toneColor(tone) {
        return { good: "#5ac85a", bad: "#f0616d", attention: "#f0994a", review: "#6ba6f0", requested: "#b09cf5" }[tone] ?? "#a8a8a8"
    }

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        model: page.controller.pullRequests
        currentIndex: page.controller.pullIndex
        // A new list resets it, so put it back where the keyboard is.
        onModelChanged: currentIndex = Qt.binding(() => page.controller.pullIndex)
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: row
            required property int index
            required property var modelData
            readonly property int headingHeight: modelData.heading ? 24 : 0
            width: ListView.view.width
            height: headingHeight + 47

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
                height: 47
                radius: 6
                color: row.ListView.isCurrentItem ? Theme.selection : hover.hovered ? "#282828" : "transparent"

                PanelText {
                    id: title
                    text: row.modelData.title
                    elide: Text.ElideRight
                    font.weight: Font.Medium
                    y: 4
                    anchors { left: parent.left; leftMargin: 12; right: label.left; rightMargin: 12 }
                }
                PanelText {
                    id: label
                    text: row.modelData.label
                    color: "#808080"
                    font.pixelSize: 12
                    anchors { right: parent.right; rightMargin: 12; baseline: title.baseline }
                }
                Row {
                    spacing: 6
                    x: 12
                    y: 25
                    width: parent.width - 24
                    clip: true
                    Repeater {
                        model: row.modelData.chips
                        Rectangle {
                            id: chip
                            required property var modelData
                            readonly property color tone: page.toneColor(modelData.tone)
                            width: words.implicitWidth + 12
                            height: 17
                            radius: 8
                            color: Qt.alpha(tone, 0.15)
                            PanelText {
                                id: words
                                anchors.centerIn: parent
                                text: chip.modelData.text
                                color: chip.tone
                                font { pixelSize: 11; weight: Font.Medium }
                            }
                        }
                    }
                }
                HoverHandler { id: hover }
                TapHandler { onTapped: page.controller.clickRow(row.index) }
            }
        }
    }
    PanelText {
        visible: list.count === 0
        anchors.centerIn: parent
        width: parent.width - 80
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        text: page.controller.pullNote
        color: "#808080"
    }
}
