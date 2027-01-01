import QtQuick

// Names, messages and paths come from agents, so never read one as markup.
Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    maximumLineCount: 1
    color: "#f0f0f0"
    font { family: "Segoe UI"; pixelSize: 13 }
}
