import QtQuick
import LittleArms

// A toolbar or header glyph: no chrome until hovered.
Rectangle {
    id: button
    property alias icon: glyph.name
    property real iconSize: 16
    property color tint: Style.t.text
    property real restOpacity: 0.62
    property bool showDot: false
    property bool active: false
    property bool acceptsRightClick: false
    readonly property bool hovered: mouse.containsMouse
    signal clicked()
    signal rightClicked()

    implicitWidth: 28
    implicitHeight: 28
    radius: Style.r(7)
    color: mouse.pressed ? Qt.alpha(Style.t.text, 0.14)
         : (mouse.containsMouse || active) ? Qt.alpha(Style.t.text, 0.08) : "transparent"
    Behavior on color { ColorAnimation { duration: Style.ms(90) } }

    Icon {
        id: glyph
        anchors.centerIn: parent
        size: button.iconSize
        color: Qt.alpha(button.tint, mouse.containsMouse || button.active ? 0.95 : button.restOpacity)
    }

    Rectangle {
        visible: button.showDot
        width: 6
        height: 6
        radius: 3
        color: Style.t.accent
        x: glyph.x + glyph.width - 3
        y: glyph.y - 1
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: button.acceptsRightClick ? (Qt.LeftButton | Qt.RightButton) : Qt.LeftButton
        onClicked: ev => {
            if (ev.button === Qt.RightButton) button.rightClicked();
            else button.clicked();
        }
    }
}
