pragma Singleton
import QtQuick

// The accent colour, which Panel.qml sets from Settings.
QtObject {
    property color accent: "#3b82e0"
    readonly property color selection: Qt.tint("#1e1e1e", Qt.alpha(accent, 0.3))
}
