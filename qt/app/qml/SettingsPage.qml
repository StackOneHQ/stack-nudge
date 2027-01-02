import QtQuick

Item {
    id: page

    required property var controller
    readonly property var settings: controller.settings
    readonly property bool hasWsl: Qt.platform.os === "windows"
    readonly property string wslNote: hasWsl ? " Agents in WSL show while it's running." : ""

    ListView {
        id: sidebar
        width: 140
        y: 2
        height: parent.height - 2
        spacing: 2
        clip: true
        model: page.settings.categories
        currentIndex: page.settings.category
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            id: entry
            required property int index
            required property string modelData
            readonly property bool current: index === page.settings.category
            width: sidebar.width
            height: 26
            radius: 6
            color: current ? (page.settings.inRows ? "#333333" : Theme.selection) : over.hovered ? "#282828" : "transparent"
            PanelText {
                text: entry.modelData
                color: entry.current ? "#f0f0f0" : "#b0b0b0"
                anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
            }
            HoverHandler { id: over }
            TapHandler { onTapped: page.controller.clickCategory(entry.index) }
        }
    }
    Rectangle { id: divider; x: sidebar.width + 6; width: 1; height: parent.height; color: "#333333" }

    ListView {
        id: list
        anchors { left: divider.right; leftMargin: 6; right: parent.right; top: parent.top; topMargin: 2; bottom: parent.bottom; bottomMargin: note.text ? note.implicitHeight + 6 : 0 }
        spacing: 2
        clip: true
        model: page.settings.rows
        currentIndex: page.settings.row
        // A new list resets it, so put it back where the keyboard is.
        onModelChanged: currentIndex = Qt.binding(() => page.settings.row)
        highlightMoveDuration: 0
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            id: row
            required property int index
            required property var modelData
            readonly property bool current: page.settings.inRows && index === page.settings.row
            readonly property bool picking: current && page.settings.picking
            width: ListView.view.width
            height: 33
            radius: 6
            color: current ? Theme.selection : over.hovered ? "#282828" : "transparent"
            PanelText {
                text: row.modelData.label
                anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
            }
            Rectangle {
                visible: row.modelData.kind === "toggle"
                width: 32
                height: 18
                radius: 9
                color: row.modelData.on ? Theme.accent : "#4a4a4a"
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    color: "#f0f0f0"
                    x: row.modelData.on ? 16 : 2
                    y: 2
                }
            }
            PanelText {
                visible: row.modelData.kind !== "toggle"
                text: row.picking ? "\u2039  " + row.modelData.value + "  \u203A" : row.modelData.value
                color: row.picking ? "#f0f0f0" : row.modelData.on ? "#5ac85a" : "#a0a0a0"
                font.weight: row.picking ? Font.DemiBold : Font.Normal
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            }
            HoverHandler { id: over }
            TapHandler { onTapped: page.controller.clickRow(row.index) }
        }
    }
    PanelText {
        id: note
        readonly property string category: page.settings.categories[page.settings.category]
        visible: text !== ""
        anchors { left: list.left; leftMargin: 12; right: parent.right; rightMargin: 12; bottom: parent.bottom; bottomMargin: 6 }
        topPadding: 8
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        color: "#808080"
        font.pixelSize: 12
        text: category === "GitHub"
            ? "GitHub is read with its gh tool, " + (page.hasWsl ? "in Windows or WSL, " : "") + "where you've run gh auth login. StackNudge never sees your token. Activity is checked every 3 minutes."
            : category === "Slack"
            ? "For when you're away: your Slack app's bot messages you. Copy its token (xoxb-…), and paste it here. Your member ID is looked up in Slack from your git email, or paste that too."
            : category !== "Agents" ? ""
            : page.settings.rows.length
            ? "Connecting adds StackNudge's hooks to the agent's settings, after saving a copy of the file. Sessions already open may need restarting." + page.wslNote
            : "No Claude Code or Codex found." + page.wslNote
    }
}
