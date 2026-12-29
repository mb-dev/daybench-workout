import XCTest
@testable import WorkoutCore

/// The published JSON Schema (`scripts/program-schema`) and the importer
/// are two descriptions of one format. These tests hold them together:
/// the schema's value lists must be the ones the app would generate today,
/// and the importer must give the recorded verdict on every case the
/// Python validator is tested against (`cases.json` is read by both).
final class ProgramSchemaAgreementTests: XCTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let schemaDirectory = repositoryRoot.appendingPathComponent("scripts/program-schema")

    private func json(_ url: URL) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    func testCommittedSchemaCarriesTheCurrentValueLists() throws {
        let schema = try XCTUnwrap(json(Self.schemaDirectory.appendingPathComponent("program.schema.json")) as? [String: Any])
        let definitions = try XCTUnwrap(schema["$defs"] as? [String: Any])
        for (name, values) in try ProgramVocabulary.bundled() {
            let definition = try XCTUnwrap(definitions[name] as? [String: Any], name)
            XCTAssertEqual(
                definition["enum"] as? [String], values,
                "\(name) is stale: run scripts/program-schema/export.py and re-export to the program repositories"
            )
        }
    }

    func testImporterGivesTheRecordedVerdictOnEverySharedCase() throws {
        let suite = try XCTUnwrap(json(Self.schemaDirectory.appendingPathComponent("cases.json")) as? [String: Any])
        let baseURL = Self.repositoryRoot.appendingPathComponent(try XCTUnwrap(suite["base"] as? String))
        let base = try json(baseURL)
        XCTAssertNoThrow(try load(base, named: baseURL.lastPathComponent), "the unmodified base must load")

        for case let entry as [String: Any] in try XCTUnwrap(suite["cases"] as? [Any]) {
            let name = try XCTUnwrap(entry["name"] as? String)
            var program = base
            for case let op as [String: Any] in try XCTUnwrap(entry["ops"] as? [Any]) {
                if let path = op["set"] as? [Any] {
                    program = Self.replacing(program, at: path[...], with: op["value"])
                } else if let path = op["delete"] as? [Any] {
                    program = Self.replacing(program, at: path[...], with: nil)
                }
            }
            let refused = (try? load(program, named: baseURL.lastPathComponent)) == nil
            XCTAssertEqual(
                refused, entry["swift"] as? String == "refuse",
                "\(name): the importer \(refused ? "refused" : "accepted") this file; cases.json says otherwise"
            )
        }
    }

    private func load(_ program: Any, named name: String) throws -> ContentSet {
        let data = try JSONSerialization.data(withJSONObject: program)
        return try ContentImporter.load(files: ContentActivation.mergingBundledFiles(into: [(name: name, data: data)]))
    }

    /// `value == nil` removes the key or element at `path`.
    private static func replacing(_ node: Any, at path: ArraySlice<Any>, with value: Any?) -> Any {
        guard let head = path.first else { return value as Any }
        let rest = path.dropFirst()
        if let key = head as? String, var object = node as? [String: Any] {
            if rest.isEmpty {
                object[key] = value
            } else if let child = object[key] {
                object[key] = replacing(child, at: rest, with: value)
            }
            return object
        }
        if let index = head as? Int, var array = node as? [Any], array.indices.contains(index) {
            if rest.isEmpty {
                if let value { array[index] = value } else { array.remove(at: index) }
            } else {
                array[index] = replacing(array[index], at: rest, with: value)
            }
            return array
        }
        return node
    }
}
