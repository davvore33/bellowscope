import XCTest
@testable import Rangefinder

final class LUTParserTests: XCTestCase {
    private func writeFixture(_ content: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("cube")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testValidCubeWithCommentsAndTitleIsParsed() throws {
        let url = try writeFixture("""
        # commento
        TITLE "Test"
        LUT_3D_SIZE 2

        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        1.0 1.0 1.0
        """)
        defer { try? FileManager.default.removeItem(at: url) }

        let lut = try LUTParser.parse(contentsOf: url, title: "Test")
        XCTAssertEqual(lut.size, 2)
        XCTAssertEqual(lut.rgbaData.count, 2 * 2 * 2 * 4)
        XCTAssertEqual(Array(lut.rgbaData[0..<4]), [0, 0, 0, 1])
    }

    func test1DLUTIsRejected() throws {
        let url = try writeFixture("""
        LUT_1D_SIZE 2
        0.0 0.0 0.0
        1.0 1.0 1.0
        """)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try LUTParser.parse(contentsOf: url, title: "Test")) { error in
            XCTAssertEqual(error as? LUTParseError, .unsupported1D)
        }
    }

    func testMismatchedTripleCountIsMalformed() throws {
        let url = try writeFixture("""
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        """)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try LUTParser.parse(contentsOf: url, title: "Test")) { error in
            XCTAssertEqual(error as? LUTParseError, .malformed)
        }
    }
}
