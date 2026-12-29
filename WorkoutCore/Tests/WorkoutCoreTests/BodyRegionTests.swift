import XCTest
@testable import WorkoutCore

/// The per-region mobility dose (v3) needs every flexibility drill that
/// counts toward a region to say which one — file format, validation and
/// the shipped content's tags.
final class BodyRegionTests: XCTestCase {
    private func exerciseJSON(region: String?) -> Data {
        let regionField = region.map { "\"region\": \"\($0)\"," } ?? ""
        return Data("""
        {
          "id": "sample-hold", "name": "Sample Hold", "pattern": "Hip", "category": "mobility",
          \(regionField)
          "evidence": { "usefulness": 4, "functionalArea": "Hip", "programRole": "Mobility Skill", "station": "open-floor", "sources": ["made up"], "trackingRule": "Track mobility outcome." }
        }
        """.utf8)
    }

    private func decode(region: String?) throws -> Exercise {
        try JSONDecoder().decode(ExerciseFileDTO.self, from: exerciseJSON(region: region)).exercise()
    }

    func testRegionDecodesAndSurvivesDTORoundTrip() throws {
        let tagged = try decode(region: "hip-rotators")
        XCTAssertEqual(tagged.region, .hipRotators)
        XCTAssertEqual(try ExerciseFileDTO(exercise: tagged).exercise(), tagged)
        XCTAssertEqual(ExerciseFileDTO(exercise: tagged).region, "hip-rotators")

        let untagged = try decode(region: nil)
        XCTAssertNil(untagged.region)
        XCTAssertNil(ExerciseFileDTO(exercise: untagged).region)
    }

    func testEveryRegionSpellingRoundTrips() throws {
        XCTAssertEqual(
            Set(BodyRegion.allCases.map(\.rawValue)),
            ["hamstrings", "lats-shoulders", "calves", "hip-flexors", "hip-rotators", "adductors"]
        )
        for region in BodyRegion.allCases {
            XCTAssertEqual(try decode(region: region.rawValue).region, region)
        }
    }

    func testUnknownRegionIsRejectedNamingFieldValueAndExercise() throws {
        XCTAssertThrowsError(try decode(region: "neck")) { error in
            XCTAssertEqual(
                error as? ContentValidationError,
                .unknownValue(field: "region", value: "neck", context: "sample-hold")
            )
            XCTAssertEqual("\(error)","sample-hold: unknown region \"neck\".")
        }
        // Raw values are exact: the Swift case name is not a file spelling.
        XCTAssertThrowsError(try decode(region: "latsShoulders"))
    }

    /// Every drill the v3 mobility sections name, with the region it
    /// doses. A tag dropped or mistyped in a content edit fails here.
    func testShippedDrillsCarryTheirV3Region() {
        let expected: [String: BodyRegion] = [
            "practice-fold-check": .hamstrings,
            "practice-fold-lift": .hamstrings,
            "practice-roll-down": .hamstrings,
            "practice-fold-rest": .hamstrings,
            "practice-long-hang": .latsShoulders,
            "practice-rack-side-stretch": .latsShoulders,
            "practice-prone-y-raise": .latsShoulders,
            "practice-rest-side-reach": .latsShoulders,
            "practice-post-side-easy": .latsShoulders,
            "practice-rest-hip-switch": .hipRotators,
            "practice-figure-four-easy": .hipRotators,
            "practice-hip-front-hold": .hipFlexors,
            "practice-butterfly-rest": .adductors,
            "practice-break-calf-straight": .calves,
        ]
        let snapshot = BundledContent.snapshot()
        for (id, region) in expected {
            XCTAssertEqual(snapshot.exercisesByID[id]?.region, region, "\(id)")
        }
        XCTAssertEqual(
            Set(snapshot.exercises.compactMap(\.region)), Set(BodyRegion.allCases),
            "every region needs at least one drill to dose it"
        )
    }
}
