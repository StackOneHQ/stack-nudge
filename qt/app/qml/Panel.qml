import QtQuick
import QtQuick.Window

// Keys are routed in C++ (core/keyactions.cpp) before this window sees them.
Window {
    id: panel

    required property var controller

    width: 620
    height: 340
    color: "transparent"
    title: "StackNudge"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint

    Binding { target: Theme; property: "accent"; value: panel.controller.accent }

    Rectangle {
        anchors.fill: parent
        color: "#1e1e1e"
        radius: 10
        border.color: "#3a3a3a"
        clip: true

        Item {
            id: header
            width: parent.width
            height: 40

            DragHandler {
                target: null
                onActiveChanged: if (active) panel.startSystemMove()
            }
            Image {
                id: logo
                source: "qrc:/logo.png"
                height: 20
                fillMode: Image.PreserveAspectFit
                mipmap: true
                anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            }
            TabStrip {
                id: strip
                controller: panel.controller
                anchors { left: logo.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            }
            PanelText {
                text: panel.controller.notice ? panel.controller.notice
                    : panel.controller.muteLabel ? "Muted " + panel.controller.muteLabel : panel.controller.hotkeyLabel
                color: panel.controller.notice || panel.controller.muteLabel ? "#f0994a" : "#808080"
                font.pixelSize: 12
                horizontalAlignment: Text.AlignRight
                anchors { left: strip.right; leftMargin: 10; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            }
            Rectangle { width: parent.width; height: 1; color: "#333333"; anchors.bottom: parent.bottom }
        }

        Item {
            id: body
            anchors { top: header.bottom; bottom: footer.top; left: parent.left; right: parent.right; margins: 5 }

            FilterChips {
                id: filters
                visible: events.visible && panel.controller.filterChips.length > 0
                width: parent.width
                controller: panel.controller
            }
            ListView {
                id: events
                anchors { fill: parent; topMargin: panel.controller.filterChips.length > 0 ? filters.height + 2 : 0 }
                visible: panel.controller.page === "events"
                clip: true
                model: panel.controller.store
                currentIndex: panel.controller.store.selectedIndex
                highlightMoveDuration: 0
                boundsBehavior: Flickable.StopAtBounds
                // Named here so a role the History rows don't have isn't required.
                delegate: EventRow {
                    required property var model
                    width: ListView.view.width
                    selected: ListView.isCurrentItem
                    blocking: model.blocking
                    unread: model.unread
                    snoozed: model.snoozed
                    members: model.members
                    expanded: model.expanded
                    shown: model.shown
                    onActivated: panel.controller.clickRow(index)
                    onCommentActivated: comment => panel.controller.clickComment(index, comment)
                }
            }
            PanelText {
                visible: events.visible && panel.controller.store.shownCount === 0
                anchors.centerIn: parent
                text: events.count > 0 ? "The chips above hide everything here"
                    : panel.controller.needsSetup ? "No agents connected yet. Press " + (Qt.platform.os === "osx" ? "\u2318," : "Ctrl+,") + " and open Agents to connect one."
                                                  : "No nudges yet"
                color: "#808080"
                font.pixelSize: 14
            }
            HistoryPane { anchors.fill: parent; visible: panel.controller.page === "history"; controller: panel.controller }
            SessionsPage { anchors.fill: parent; visible: panel.controller.page === "sessions"; controller: panel.controller }
            UsagePage { anchors.fill: parent; visible: panel.controller.page === "usage" && !panel.controller.onGraph; controller: panel.controller }
            TokenGraph { anchors.fill: parent; visible: panel.controller.page === "usage" && panel.controller.onGraph; controller: panel.controller }
            OutcomesOverview { anchors.fill: parent; visible: panel.controller.page === "outcomes" && !panel.controller.onTickets; controller: panel.controller }
            TicketsPage { anchors.fill: parent; visible: panel.controller.page === "outcomes" && panel.controller.onTickets; controller: panel.controller }
            PullRequestsPage { anchors.fill: parent; visible: panel.controller.page === "pulls"; controller: panel.controller }
            PhrasesPage { anchors.fill: parent; visible: panel.controller.page === "phrases"; controller: panel.controller }
            SettingsPage { anchors.fill: parent; visible: panel.controller.page === "settings"; controller: panel.controller }
            ChoiceMenu { x: 6; y: 4; visible: panel.controller.menuOpen; controller: panel.controller }
        }

        Rectangle {
            id: footer
            width: parent.width
            height: 36
            color: "#272727"
            radius: 10
            anchors.bottom: parent.bottom
            Rectangle { width: parent.width; height: 10; color: parent.color }
            Rectangle { width: parent.width; height: 1; color: "#3a3a3a" }

            Row {
                spacing: 11
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                Repeater {
                    model: panel.controller.hints
                    KeyHint {
                        required property var modelData
                        label: modelData.label
                        key: modelData.key
                        available: modelData.available
                    }
                }
                KeyHint { label: panel.controller.canCancel ? "Cancel" : "Hide"; key: "Esc" }
            }
        }
    }
}
