import XCTest
@testable import Rangefinder

/// Ingressi ostili e garanzie di riservatezza. L'unico file che arriva da fuori è la LUT `.cube`.
/// I controlli statici su tutti i sorgenti e sul repository stanno in `scripts/security.py`.
final class SecurityTests: XCTestCase {
    private func cube(_ text: String, name: String = "hostile.cube") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func assertRejected(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let url = try cube(text)
        XCTAssertThrowsError(try LUTParser.parse(contentsOf: url, title: "x"), file: file, line: line)
    }

    private var identity: String {
        (0..<8).map { "\($0 & 1) \(($0 >> 1) & 1) \(($0 >> 2) & 1)" }.joined(separator: "\n")
    }

    func testLUTWithAbsurdSizeIsRejectedWithoutCrashing() throws {
        for size in ["3000000", "9223372036854775807", "129", "1", "0", "-2", "abc"] {
            try assertRejected("LUT_3D_SIZE \(size)\n" + identity)
        }
    }

    func testMalformedLUTIsRejected() throws {
        try assertRejected("")
        try assertRejected(identity)
        try assertRejected("LUT_1D_SIZE 2\n0 0 0\n1 1 1")
        try assertRejected("LUT_3D_SIZE 2\n0 0 0")
        try assertRejected("LUT_3D_SIZE 2\n" + identity + "\n1 1 1")
        try assertRejected("LUT_3D_SIZE 2\n" + identity.replacingOccurrences(of: "1 1 1", with: "-nan 1 1"))
        try assertRejected("LUT_3D_SIZE 2\n" + identity.replacingOccurrences(of: "1 1 1", with: "1e999 1 1"))
        let binary = FileManager.default.temporaryDirectory.appendingPathComponent("binary.cube")
        try Data([0xff, 0xfe, 0x00, 0xd8, 0x80]).write(to: binary)
        XCTAssertThrowsError(try LUTParser.parse(contentsOf: binary, title: "x"))
    }

    func testOversizedLUTFileIsNotLoaded() throws {
        let url = try cube("LUT_3D_SIZE 2\n" + identity + "\n", name: "huge.cube")
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 101 * 1024 * 1024)
        try handle.close()
        XCTAssertThrowsError(try LUTParser.parse(contentsOf: url, title: "x"))
    }

    func testValidLUTStillLoads() throws {
        let url = try cube("LUT_3D_SIZE 2\n" + identity)
        XCTAssertEqual(try LUTParser.parse(contentsOf: url, title: "x").size, 2)
    }

    func testRejectedImportLeavesNothingInTheLibrary() throws {
        let url = try cube("LUT_3D_SIZE 3000000\n", name: "rejected-\(UUID().uuidString).cube")
        XCTAssertThrowsError(try LUTLibrary.importLUT(from: url))
        XCTAssertNil(LUTLibrary.url(forRelativePath: "Importate/" + url.lastPathComponent))
    }

    func testEventLogDoesNotGrowForever() throws {
        let url = try cube(String(repeating: "x", count: 100), name: "log.jsonl")
        EventLog.discardIfTooLarge(url, limit: 200)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        EventLog.discardIfTooLarge(url, limit: 50)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCorruptedStoredProfileIsIgnored() throws {
        let suite = "security.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for data in [Data(), Data("{".utf8), Data("[1]".utf8), Data(#"{"zoom":"x"}"#.utf8)] {
            defaults.set(data, forKey: "profile.c1")
            XCTAssertNil(ProfileSlot.c1.load(for: .photo, from: defaults))
        }
    }

    func testPrivacyManifestDeclaresNoTrackingAndTheAPIsUsed() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let declared = Set((manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? [])
            .compactMap { $0["NSPrivacyAccessedAPIType"] as? String })
        for category in ["UserDefaults", "DiskSpace", "SystemBootTime"] {
            XCTAssertTrue(declared.contains("NSPrivacyAccessedAPICategory" + category), category)
        }
    }

    func testAppExposesNothingToOtherApps() {
        let info = Bundle.main.infoDictionary ?? [:]
        for key in ["UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace", "CFBundleURLTypes",
                    "CFBundleDocumentTypes", "NSAppTransportSecurity"] {
            XCTAssertNil(info[key], key)
        }
        for key in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription",
                    "NSPhotoLibraryAddUsageDescription", "NSLocationWhenInUseUsageDescription"] {
            XCTAssertNotNil(info[key], key)
        }
        // Solo aggiunta al Rullino: la libreria non si legge.
        XCTAssertNil(info["NSPhotoLibraryUsageDescription"])
    }
}
