import CoreGraphics
import Testing
@testable import Voz

@Test(arguments: [true, false])
func indicatorWindowLeavesRoomForThePreview(hasNotch: Bool) {
    let screen = ScreenMetrics(
        frame: CGRect(x: 1800, y: 200, width: 1800, height: 1169), safeAreaTop: hasNotch ? 38 : 0,
        leftAreaWidth: hasNotch ? 790 : nil, rightAreaWidth: hasNotch ? 790 : nil, visibleMinY: 270
    )
    let layout = IndicatorLayout.make(screen: screen)
    let frame = layout.windowFrame
    #expect(frame.midX == screen.frame.midX)
    if hasNotch {
        #expect(frame.maxY == screen.frame.maxY)
    } else {
        #expect(frame.minY == layout.panelFrame.minY)
        #expect(layout.panelFrame.minY >= screen.visibleMinY)
    }
    #expect(frame.contains(layout.panelFrame))
    #expect(frame.width >= IndicatorLayout.previewWidth)
    #expect(frame.width >= layout.panelFrame.width + 2 * IndicatorLayout.dropShadowRoom)
    #expect(screen.frame.contains(frame))
}

@Test func dropSensorCoversOnlyTheNotch() {
    let screen = ScreenMetrics(
        frame: CGRect(x: 1800, y: 200, width: 1800, height: 1169), safeAreaTop: 38,
        leftAreaWidth: 790, rightAreaWidth: 790, visibleMinY: 270
    )
    let sensor = IndicatorLayout.make(screen: screen).dropSensorFrame
    #expect(sensor == CGRect(x: 1800 + 790, y: 200 + 1169 - 38, width: 220, height: 38))
}

@Test func dropSensorOnAScreenWithoutANotchCoversThePill() {
    let screen = ScreenMetrics(
        frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), safeAreaTop: 0,
        leftAreaWidth: nil, rightAreaWidth: nil, visibleMinY: 70
    )
    let layout = IndicatorLayout.make(screen: screen)
    #expect(layout.dropSensorFrame == layout.panelFrame)
}

private let islandScreen = ScreenMetrics(
    frame: CGRect(x: 0, y: 0, width: 1800, height: 1182), safeAreaTop: 47.5,
    leftAreaWidth: 865, rightAreaWidth: 865, visibleMinY: 70
)

@Test func aNarrowCameraCutoutIsAnIslandAndAWideOneIsANotch() {
    let notchScreen = ScreenMetrics(
        frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), safeAreaTop: 38,
        leftAreaWidth: 790, rightAreaWidth: 790, visibleMinY: 70
    )
    #expect(IndicatorLayout.make(screen: islandScreen).style == .island)
    #expect(IndicatorLayout.make(screen: notchScreen).style == .notch)
}

@Test func islandWingsStayClearOfTheIslandWhileTheMicrophoneIsOn() {
    let layout = IndicatorLayout.make(screen: islandScreen)
    let widenedIsland = CGRect(x: 865 - 41, y: 1182 - 47.5, width: 41 + 70 + 52, height: 47.5)
    let leadingWing = CGRect(x: layout.panelFrame.minX, y: layout.panelFrame.minY, width: IndicatorLayout.sideWidth, height: layout.panelFrame.height)
    let trailingWing = leadingWing.offsetBy(dx: layout.panelFrame.width - IndicatorLayout.sideWidth, dy: 0)
    #expect(leadingWing.maxX < widenedIsland.minX)
    #expect(trailingWing.minX > widenedIsland.maxX)
    #expect(layout.dropSensorFrame.contains(widenedIsland.insetBy(dx: 0, dy: 4)))
}

@Test func islandIndicatorFloatsInsideTheMenuBarAndRestsBehindTheCamera() {
    let layout = IndicatorLayout.make(screen: islandScreen)
    let menuBar = CGRect(x: 0, y: 1182 - 47.5, width: 1800, height: 47.5)
    let camera = CGRect(x: 865, y: 1182 - 47.5, width: 70, height: 47.5)
    #expect(menuBar.contains(layout.panelFrame))
    #expect(layout.panelFrame.maxY < menuBar.maxY)
    #expect(camera.contains(layout.collapsedFrame))
    #expect(layout.panelFrame.contains(layout.collapsedFrame))
    #expect(islandScreen.frame.contains(layout.windowFrame))
    #expect(layout.windowFrame.contains(layout.panelFrame))
}
