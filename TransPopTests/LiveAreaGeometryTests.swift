import CoreGraphics
import Testing
@testable import TransPop

struct LiveAreaGeometryTests {
    typealias G = LiveAreaGeometry
    let area = CGRect(x: 100, y: 100, width: 400, height: 100)
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    // The outline runs along x 99 and 501, y 99 and 201 (1 pt outside the area); the band is 4 pt
    // either side of it: x 95…103 and 497…505, y 95…103 and 197…205.

    @Test func theInsideOfTheAreaIsNotPartOfTheFrame() {
        #expect(G.zone(at: CGPoint(x: 300, y: 150), area: area) == .none)
        #expect(G.zone(at: CGPoint(x: 104, y: 104), area: area) == .none)
    }

    @Test func thePointerOnTheOutlineOrJustEitherSideGrabsIt() {
        for y in [197.5, 200, 201, 204.5] as [CGFloat] {
            #expect(G.zone(at: CGPoint(x: 300, y: y), area: area) == .edge)
        }
        #expect(G.zone(at: CGPoint(x: 96, y: 150), area: area) == .edge)
        #expect(G.zone(at: CGPoint(x: 102, y: 150), area: area) == .edge)
    }

    @Test func theCornersResize() {
        #expect(G.zone(at: CGPoint(x: 99, y: 201), area: area) == .corner(.topLeft))
        #expect(G.zone(at: CGPoint(x: 501, y: 201), area: area) == .corner(.topRight))
        #expect(G.zone(at: CGPoint(x: 99, y: 99), area: area) == .corner(.bottomLeft))
        #expect(G.zone(at: CGPoint(x: 501, y: 99), area: area) == .corner(.bottomRight))
        // Along an edge, within the corner length from the band's corner.
        #expect(G.zone(at: CGPoint(x: 95 + G.cornerLength - 1, y: 201), area: area) == .corner(.topLeft))
        #expect(G.zone(at: CGPoint(x: 95 + G.cornerLength + 1, y: 201), area: area) == .edge)
    }

    @Test func outsideTheBandIsNothing() {
        #expect(G.zone(at: CGPoint(x: 300, y: 206), area: area) == .none)
        #expect(G.zone(at: CGPoint(x: 50, y: 150), area: area) == .none)
    }

    @Test func theStopButtonSitsOutsideTheTopRightCorner() {
        let button = G.stopButtonRect(for: area)
        #expect(button.minX > area.maxX + G.outlineWidth)
        #expect(button.minY > area.maxY + G.outlineWidth)
        #expect(G.zone(at: CGPoint(x: button.midX, y: button.midY), area: area) == .stopButton)
        #expect(G.frameWindowRect(for: area).contains(button))
        #expect(G.frameWindowRect(for: area).contains(G.bandRect(around: area)))
    }

    @Test func theHoverSignIsCenteredOnTheOutline() {
        #expect(G.hintCenter(for: .corner(.topLeft), pointer: CGPoint(x: 97, y: 203), area: area) == CGPoint(x: 99, y: 201))
        #expect(G.hintCenter(for: .corner(.bottomRight), pointer: CGPoint(x: 503, y: 97), area: area) == CGPoint(x: 501, y: 99))
        #expect(G.hintCenter(for: .edge, pointer: CGPoint(x: 300, y: 204), area: area) == CGPoint(x: 300, y: 201))
        #expect(G.hintCenter(for: .edge, pointer: CGPoint(x: 300, y: 198), area: area) == CGPoint(x: 300, y: 201))
        #expect(G.hintCenter(for: .edge, pointer: CGPoint(x: 250, y: 96), area: area) == CGPoint(x: 250, y: 99))
        #expect(G.hintCenter(for: .edge, pointer: CGPoint(x: 102, y: 150), area: area) == CGPoint(x: 99, y: 150))
        #expect(G.hintCenter(for: .edge, pointer: CGPoint(x: 504, y: 130), area: area) == CGPoint(x: 501, y: 130))
        #expect(G.hintCenter(for: .stopButton, pointer: .zero, area: area) == nil)
    }

    @Test func theFrameWindowHasRoomForTheSignAroundTheBand() {
        let window = G.frameWindowRect(for: area)
        let room = G.bandRect(around: area).insetBy(dx: -G.hintDiameter / 2, dy: -G.hintDiameter / 2)
        #expect(window.contains(room))
    }

    @Test func resizingKeepsTheOppositeCorner() {
        let bigger = G.resized(area, corner: .topRight, by: CGVector(dx: 50, dy: 20), within: screen)
        #expect(bigger == CGRect(x: 100, y: 100, width: 450, height: 120))
        let fromBottomLeft = G.resized(area, corner: .bottomLeft, by: CGVector(dx: 30, dy: -40), within: screen)
        #expect(fromBottomLeft == CGRect(x: 130, y: 60, width: 370, height: 140))
    }

    @Test func resizingStopsAtTheMinimumAndTheScreen() {
        let tiny = G.resized(area, corner: .topLeft, by: CGVector(dx: 1000, dy: -1000), within: screen)
        #expect(tiny.size == G.minimumAreaSize)
        #expect(tiny.maxX == area.maxX && tiny.minY == area.minY)
        let huge = G.resized(area, corner: .topRight, by: CGVector(dx: 5000, dy: 5000), within: screen)
        #expect(huge == CGRect(x: 100, y: 100, width: 900, height: 700))
    }

    @Test func movingKeepsTheAreaWholeOnScreen() {
        #expect(G.moved(area, by: CGVector(dx: 20, dy: -10), within: screen) == area.offsetBy(dx: 20, dy: -10))
        #expect(G.moved(area, by: CGVector(dx: -500, dy: 2000), within: screen) == CGRect(x: 0, y: 700, width: 400, height: 100))
    }

    @Test func aSmallDrawnAreaGrowsToTheMinimum() {
        let grown = G.atLeastMinimumSize(CGRect(x: 200, y: 200, width: 10, height: 80), within: screen)
        #expect(grown == CGRect(x: 205 - G.minimumAreaSize.width / 2, y: 200, width: G.minimumAreaSize.width, height: 80))
        let atCorner = G.atLeastMinimumSize(CGRect(x: 0, y: 0, width: 5, height: 5), within: screen)
        #expect(atCorner.origin == .zero && atCorner.size == G.minimumAreaSize)
        #expect(G.atLeastMinimumSize(area, within: screen) == area)
    }

    @Test func theBoxStartsOverTheAreaAsWideAsIt() {
        let box = G.defaultBox(for: area)
        #expect(box.anchor == CGPoint(x: 100, y: 200))
        #expect(box.width == 400)
        #expect(G.boxFrame(anchor: box.anchor, width: box.width, height: 40, screen: screen) == CGRect(x: 100, y: 160, width: 400, height: 40))
    }

    @Test func theBoxGrowsDownAndMovesUpOnlyAtTheScreenBottom() {
        let anchor = CGPoint(x: 100, y: 60)
        #expect(G.boxFrame(anchor: anchor, width: 300, height: 50, screen: screen).minY == 10)
        #expect(G.boxFrame(anchor: anchor, width: 300, height: 90, screen: screen) == CGRect(x: 100, y: 0, width: 300, height: 90))
        #expect(G.boxFrame(anchor: CGPoint(x: 900, y: 500), width: 300, height: 50, screen: screen).maxX == 1000)
    }

    @Test func theBoxEdgesResizeAndTheInsideMoves() {
        let box = CGRect(x: 100, y: 100, width: 300, height: 50)
        // The sides take the mouse 4 pt either side of them.
        #expect(G.boxZone(at: CGPoint(x: 97, y: 120), box: box) == .leftEdge)
        #expect(G.boxZone(at: CGPoint(x: 103, y: 120), box: box) == .leftEdge)
        #expect(G.boxZone(at: CGPoint(x: 403, y: 120), box: box) == .rightEdge)
        #expect(G.boxZone(at: CGPoint(x: 250, y: 120), box: box) == .inside)
        #expect(G.boxZone(at: CGPoint(x: 50, y: 120), box: box) == .none)
        #expect(G.boxZone(at: CGPoint(x: 100, y: 160), box: box) == .none) // above the box
    }

    @Test func theBoxSignSitsOnTheSideOrUnderThePointer() {
        let box = CGRect(x: 100, y: 100, width: 300, height: 50)
        #expect(G.boxHintCenter(for: .leftEdge, pointer: CGPoint(x: 103, y: 120), box: box) == CGPoint(x: 100, y: 120))
        #expect(G.boxHintCenter(for: .rightEdge, pointer: CGPoint(x: 397, y: 140), box: box) == CGPoint(x: 400, y: 140))
        #expect(G.boxHintCenter(for: .inside, pointer: CGPoint(x: 250, y: 120), box: box) == CGPoint(x: 250, y: 120))
        #expect(G.boxHintCenter(for: .none, pointer: .zero, box: box) == nil)
    }

    @Test func resizingTheBoxKeepsTheOtherSide() {
        let anchor = CGPoint(x: 100, y: 200)
        let left = G.resizedBox(anchor: anchor, width: 300, edge: .leftEdge, by: 40, minimumWidth: 80)
        #expect(left.anchor == CGPoint(x: 140, y: 200) && left.width == 260)
        let right = G.resizedBox(anchor: anchor, width: 300, edge: .rightEdge, by: -250, minimumWidth: 80)
        #expect(right.anchor == anchor && right.width == 80)
        let leftMin = G.resizedBox(anchor: anchor, width: 300, edge: .leftEdge, by: 290, minimumWidth: 80)
        #expect(leftMin.anchor.x + leftMin.width == 400 && leftMin.width == 80)
    }
}
