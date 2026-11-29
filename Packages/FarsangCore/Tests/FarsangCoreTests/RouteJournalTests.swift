import Foundation
import Testing

@testable import FarsangCore

struct RouteJournalTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouteJournalTests-\(UUID().uuidString)", isDirectory: true)
    }

    private var journal: RouteJournal {
        RouteJournal(fileURL: directory.appendingPathComponent("route.jsonl"))
    }

    private func point(_ seconds: TimeInterval, latitude: Double = 47) -> RoutePoint {
        RoutePoint(
            timestamp: at(seconds), latitude: latitude, longitude: 8, altitude: 410, horizontalAccuracy: 5,
            verticalAccuracy: 3, course: 90, speed: 3)
    }

    @Test func loadingAJournalThatWasNeverWrittenGivesNoPoints() {
        #expect(journal.load().isEmpty)
    }

    @Test func appendedPointsLoadBackInOrder() throws {
        try journal.append([point(0), point(1)])
        try journal.append([point(2, latitude: 47.1)])
        #expect(journal.load() == [point(0), point(1), point(2, latitude: 47.1)])
    }

    @Test func appendingNothingWritesNothing() throws {
        try journal.append([])
        #expect(!FileManager.default.fileExists(atPath: journal.fileURL.path))
    }

    @Test func clearRemovesEveryPoint() throws {
        try journal.append([point(0)])
        journal.clear()
        #expect(journal.load().isEmpty)
        journal.clear()
    }

    @Test func aDamagedLineIsSkippedAndTheRestIsKept() throws {
        try journal.append([point(0)])
        let handle = try FileHandle(forWritingTo: journal.fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"timestamp\": 12, \"lat".utf8))
        try handle.close()
        try journal.append([point(1)])
        #expect(journal.load() == [point(0), point(1)])
    }

    @Test func routePointConvertsToALocationSample() {
        let sample = point(3).locationSample
        #expect(sample.timestamp == at(3))
        #expect(sample.coordinate == Coordinate(latitude: 47, longitude: 8))
        #expect(sample.horizontalAccuracy == 5)
    }
}
