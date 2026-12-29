import XCTest
@testable import WorkoutCore

/// Definition editions: dotted numbers compared per component, a file
/// with no `version` is "1", and nothing malformed gets through.
final class DefinitionVersionTests: XCTestCase {
    private func v(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> DefinitionVersion {
        try XCTUnwrap(DefinitionVersion(text), "\(text) should parse", file: file, line: line)
    }

    func testComponentsCompareNumericallyNotAsText() throws {
        XCTAssertGreaterThan(try v("1.10"), try v("1.9"), "1.10 is the tenth edition of 1, not 1.1")
        XCTAssertGreaterThan(try v("2"), try v("1.99.99"))
        XCTAssertGreaterThan(try v("1.0.1"), try v("1"))
        XCTAssertLessThan(try v("1.1"), try v("1.1.1"))
        XCTAssertGreaterThan(try v("10"), try v("9"))
    }

    func testMissingComponentsAreZeroSoTrailingZerosChangeNothing() throws {
        XCTAssertEqual(try v("1"), try v("1.0"))
        XCTAssertEqual(try v("1.1"), try v("1.1.0.0"))
        XCTAssertEqual(Set([try v("1"), try v("1.0.0")]).count, 1, "equal versions hash equal")
        XCTAssertFalse(try v("1.0") < (try v("1")))
        XCTAssertFalse(try v("1") < (try v("1.0")))
    }

    func testMalformedVersionsAreRejected() {
        for bad in ["", "v1", "1.", ".1", "1..2", "1.x", "-1", "1.-1", "1 .1", "1.1-beta", "１.１", "99999999999999999999"] {
            XCTAssertNil(DefinitionVersion(bad), "\"\(bad)\" must not parse")
        }
    }

    func testAFileWithoutAVersionIsVersionOne() throws {
        XCTAssertEqual(try DefinitionVersion.declared(nil, context: "x"), try v("1"))
        XCTAssertThrowsError(try DefinitionVersion.declared("one", context: "program p")) { error in
            guard case ContentValidationError.unknownValue(let field, let value, _) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(field, "version")
            XCTAssertEqual(value, "one")
        }
    }

    func testHeaderReadsKindIdAndVersionWithoutDecodingTheRest() throws {
        let program = Data(#"{"schema_version":1,"kind":"program","id":"p","version":"2.1","days":"not even valid"}"#.utf8)
        let header = try XCTUnwrap(try DefinitionHeader(data: program))
        XCTAssertEqual(header.key, "program/p")
        XCTAssertEqual(header.version, try v("2.1"))

        let pack = Data(#"{"schema_version":2,"kind":"exercise-pack","id":"core"}"#.utf8)
        XCTAssertEqual(try XCTUnwrap(try DefinitionHeader(data: pack)).version, .initial)
    }

    func testOnlyProgramsAndPacksAreVersionedDefinitions() throws {
        XCTAssertNil(try DefinitionHeader(data: Data(#"{"schema_version":1,"kind":"machine-collection","id":"gym"}"#.utf8)))
        XCTAssertNil(try DefinitionHeader(data: Data("not json".utf8)))
        XCTAssertThrowsError(try DefinitionHeader(data: Data(#"{"kind":"program","id":"p","version":"x"}"#.utf8)))
    }
}
