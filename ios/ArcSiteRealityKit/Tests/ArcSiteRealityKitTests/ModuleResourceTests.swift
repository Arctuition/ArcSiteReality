import Metal
import XCTest
@testable import ArcSiteRealityKit

/// The pictures and shaders ship inside the module; these checks fail if any of them is not found there.
final class ModuleResourceTests: XCTestCase {
    func testButtonPicture() {
        XCTAssertNotNil(ARModuleResources.image(named: "fence-gate-button"))
    }

    func testMetalLibraryHoldsTheFenceShaders() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        XCTAssertTrue(try ARFenceLookDetail.makeShaderLibrary().functionNames.contains("lookDetailSurface"))
    }

    func testOutputRoundTripsThroughJSON() throws {
        let json = """
        {"runs":[{"fenceStyle":1,"panelWidth":1.8288,"panelHeight":1.2192,
          "cornerPostPositions":[{"x":0,"y":0,"z":0},{"x":5.49,"y":0,"z":0}]}],
         "gates":[{"position":{"x":2,"y":0,"z":0},"width":0.9144,"runIndex":0,"doorType":"single"}],
         "snapshots":[]}
        """
        let output = try XCTUnwrap(ARFenceOutputData.fromJSONString(json))
        XCTAssertEqual(output.runs.count, 1)
        XCTAssertEqual(output.gates.count, 1)
        let encoded = try JSONEncoder().encode(output)
        let again = try XCTUnwrap(ARFenceOutputData.fromJSONString(String(decoding: encoded, as: UTF8.self)))
        XCTAssertEqual(again.runs.first?.cornerPostPositions.count, 2)
    }

    func testImperialDistanceText() {
        XCTAssertEqual(ARFenceOptions.imperialDistance(1.6), "5' 3\"")
        XCTAssertEqual(ARFenceOptions.imperialDistance(1.8288), "6' 0\"")
        XCTAssertEqual(ARFenceOptions.metricDistance(1.6), "1.60 m")
    }
}
