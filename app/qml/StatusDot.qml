import QtQuick
import QtQuick.Shapes
import LittleArms

// A tab or session's program status, with distinct color, shape, and motion:
// - working: rotating open spinner arc (or progress pie when progress is reported)
// - blocked: amber badge with "?" (question) or "!" (needs input) + pulse ring
// - error:   red badge with "×"
// - done:    green checkmark
Item {
    id: dot
    property string status: ""
    property string kind: ""
    property var progress: null
    property real size: 12
    // Background color behind the badge when overlaid on a ProgramIcon tile,
    // creating a crisp cutout rim. Leave transparent for standalone badges.
    property color cutoutColor: "transparent"
    width: size
    height: size
    visible: status !== "" && status !== "idle"

    readonly property bool isWorking: status === "working"
    readonly property bool isWorkingSpinner: isWorking && progress === null
    readonly property bool isWorkingPie: isWorking && progress !== null
    readonly property bool isBlocked: status === "blocked"
    readonly property bool isError: status === "error"
    readonly property bool isDone: status === "done"
    readonly property bool isBadge: isBlocked || isError

    readonly property color tint: isBlocked ? (Style.t.palette && Style.t.palette[3] ? Style.t.palette[3] : "#e8c46c")
                                : isError ? (Style.t.palette && Style.t.palette[1] ? Style.t.palette[1] : "#ef6b73")
                                : isDone ? (Style.t.palette && Style.t.palette[2] ? Style.t.palette[2] : "#8fcf7a")
                                : Style.t.textSecondary

    readonly property color glyphColor: isBlocked ? (Style.t.onPalette && Style.t.onPalette[3] ? Style.t.onPalette[3] : "#18181a")
                                      : isError ? (Style.t.onPalette && Style.t.onPalette[1] ? Style.t.onPalette[1] : "#ffffff")
                                      : Style.t.text

    // Expanding amber ping halo for blocked states so "needs input" stands out immediately.
    Rectangle {
        anchors.centerIn: parent
        width: dot.size
        height: dot.size
        radius: width / 2
        color: "transparent"
        border.width: 1.5
        border.color: dot.tint
        visible: dot.isBlocked && Prefs.animateBlockedTabs && !Style.reduceMotion && dot.pingOpacity > 0.01
        opacity: dot.pingOpacity
        scale: dot.pingScale
    }

    // Cutout backing when overlaid on a program icon tile.
    Rectangle {
        anchors.centerIn: parent
        width: dot.size + 2
        height: dot.size + 2
        radius: width / 2
        color: dot.cutoutColor
        visible: dot.cutoutColor.a > 0 && !dot.isDone
    }

    // Blocked / Error: filled semantic badge with an unmistakable inner glyph.
    Rectangle {
        anchors.centerIn: parent
        width: dot.size
        height: dot.size
        radius: width / 2
        visible: dot.isBadge
        color: dot.tint
        scale: dot.isBadge && Prefs.animateBlockedTabs ? dot.attentionScale : 1

        Icon {
            anchors.centerIn: parent
            name: dot.isError ? "badge-x"
                : dot.kind === "question" ? "badge-question" : "badge-exclamation"
            size: dot.isBlocked && dot.kind === "question" ? dot.size * 0.78 : dot.size * 0.72
            stroke: dot.isBlocked && dot.kind === "question" ? 3.2 : 3.6
            color: dot.glyphColor
        }
    }

    // Working (indeterminate): rotating open spinner arc, never a solid dot.
    Icon {
        anchors.centerIn: parent
        visible: dot.isWorkingSpinner
        name: "loader-circle"
        size: dot.size - 1
        stroke: 2.6
        color: dot.tint
        RotationAnimation on rotation {
            running: dot.visible && dot.isWorkingSpinner && !Style.reduceMotion
            from: 0
            to: 360
            duration: 950
            loops: Animation.Infinite
        }
    }

    // Working (determinate): progress pie.
    Shape {
        id: pie
        anchors.centerIn: parent
        width: dot.size - 1
        height: dot.size - 1
        visible: dot.isWorkingPie
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: Qt.alpha(dot.tint, 0.5)
            strokeWidth: 1.2
            fillColor: "transparent"
            PathAngleArc {
                centerX: pie.width / 2; centerY: pie.height / 2
                radiusX: pie.width / 2 - 0.6; radiusY: pie.height / 2 - 0.6
                startAngle: 0; sweepAngle: 360
            }
        }
        ShapePath {
            strokeColor: "transparent"
            fillColor: dot.tint
            startX: pie.width / 2; startY: pie.height / 2
            PathAngleArc {
                centerX: pie.width / 2; centerY: pie.height / 2
                radiusX: pie.width / 2; radiusY: pie.height / 2
                startAngle: -90
                sweepAngle: 3.6 * Math.max(0, Math.min(100, dot.progress || 0))
            }
        }
    }

    // Done: crisp green checkmark.
    Icon {
        anchors.centerIn: parent
        visible: dot.isDone
        name: "check"
        size: dot.size
        stroke: 3
        color: dot.tint
    }

    property real attentionScale: 1
    property real pingScale: 1
    property real pingOpacity: 0

    ParallelAnimation {
        running: dot.visible && dot.isBadge && Prefs.animateBlockedTabs && !Style.reduceMotion
        loops: Animation.Infinite
        onRunningChanged: {
            if (!running) {
                dot.attentionScale = 1;
                dot.pingScale = 1;
                dot.pingOpacity = 0;
            }
        }
        SequentialAnimation {
            NumberAnimation { target: dot; property: "attentionScale"; from: 1.0; to: 1.14; duration: 420; easing.type: Easing.OutSine }
            NumberAnimation { target: dot; property: "attentionScale"; from: 1.14; to: 1.0; duration: 420; easing.type: Easing.InOutSine }
            PauseAnimation { duration: 860 }
        }
        SequentialAnimation {
            ParallelAnimation {
                NumberAnimation { target: dot; property: "pingScale"; from: 1.0; to: 1.7; duration: 1050; easing.type: Easing.OutCubic }
                NumberAnimation { target: dot; property: "pingOpacity"; from: 0.75; to: 0.0; duration: 1050; easing.type: Easing.OutQuad }
            }
            PauseAnimation { duration: 650 }
        }
    }
}
