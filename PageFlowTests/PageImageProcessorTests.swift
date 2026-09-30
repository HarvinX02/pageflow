import XCTest
@testable import PageFlow

final class PageImageProcessorTests: XCTestCase {
    func testOddWidthSpreadKeepsEveryColumnInOrder() {
        let regions = PageImageProcessor.splitRegions(width: 101, height: 200, gutter: 49)
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].maxX, regions[1].minX)
        XCTAssertEqual(regions[0].width + regions[1].width, 101)
        XCTAssertEqual(regions[1].maxX, 101)
        XCTAssertEqual(regions[0].height, 200)
        XCTAssertEqual(regions[1].height, 200)
    }

    func testOutOfRangeGutterStillProducesTwoNonemptyLeaves() {
        for gutter in [-10, 200] {
            let regions = PageImageProcessor.splitRegions(width: 100, height: 150, gutter: gutter)
            XCTAssertEqual(regions.count, 2)
            XCTAssertGreaterThan(regions[0].width, 0)
            XCTAssertGreaterThan(regions[1].width, 0)
            XCTAssertEqual(regions[1].maxX, 100)
        }
    }
}
