import XCTest
@testable import WellnessCore

final class HouseholdQueueTests: XCTestCase {
    private let owner = "11111111-1111-4111-8111-111111111111"
    private func item(_ title: String, owner: String? = nil) -> QueuedHouseholdWrite {
        QueuedHouseholdWrite(owner: owner ?? self.owner, write: .insert(table: "tasks", fields: ["title": .string(title)]))
    }
    private func title(_ write: HouseholdWrite) -> String? {
        if case .insert(_, let fields) = write { return fields["title"]?.stringValue }
        return nil
    }

    func testClassifiesTemporaryProblemsAndRefusals() {
        XCTAssertEqual(HouseholdQueue.classify(nil), .done)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.connection), .retry)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.server(503)), .retry)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.server(401)), .retry)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.server(409)), .done)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.conflict), .done)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.server(403)), .refused)
        XCTAssertEqual(HouseholdQueue.classify(BackendError.invalidResponse), .refused)
    }

    func testFlushKeepsOrderOnATemporaryErrorAndSetsRefusedWritesAside() async {
        let queue = [item("a"), item("refused"), item("b"), item("other user", owner: "22222222-2222-4222-8222-222222222222")]
        var sent: [String] = []
        let offline = await HouseholdQueue.flush(queue, owner: owner) { _ in throw BackendError.connection }
        XCTAssertEqual(offline.pending.count, 4)
        XCTAssertEqual(offline.pending.first?.attempts, 1)
        XCTAssertTrue(offline.refused.isEmpty)

        let online = await HouseholdQueue.flush(offline.pending, owner: owner) { write in
            let t = self.title(write) ?? ""
            if t == "refused" { throw BackendError.server(403) }
            sent.append(t)
        }
        XCTAssertEqual(sent, ["a", "b"])
        XCTAssertEqual(online.refused.map { self.title($0.write) }, ["refused"])
        XCTAssertEqual(online.refused.first?.failure, "server 403")
        XCTAssertEqual(online.pending.map { self.title($0.write) }, ["other user"], "another user's writes are never sent")
    }

    func testAWriteThatKeepsFailingTemporarilyStopsBlockingTheQueue() async {
        var queue = [item("stuck"), item("after")]
        for _ in 0..<(HouseholdQueue.maxAttempts - 1) {
            queue = await HouseholdQueue.flush(queue, owner: owner) { _ in throw BackendError.connection }.pending
        }
        let last = await HouseholdQueue.flush(queue, owner: owner) { _ in throw BackendError.connection }
        XCTAssertEqual(last.refused.map { self.title($0.write) }, ["stuck"])
        XCTAssertEqual(last.pending.map { self.title($0.write) }, ["after"])
    }

    func testWritesAndSnapshotsSurviveOnDisk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = HouseholdFile<[QueuedHouseholdWrite]>(name: "queue.json", directory: dir)
        XCTAssertNil(file.load())
        let queue = [item("a"), QueuedHouseholdWrite(owner: owner, write: .update(table: "tasks", id: UUID().uuidString.lowercased(), fields: ["is_completed": .bool(true)])),
                     QueuedHouseholdWrite(owner: owner, write: .rpc(name: "complete_chore", args: ["p_chore_id": .string("x")]))]
        file.save(queue)
        XCTAssertEqual(file.load(), queue)
        let snapshotFile = HouseholdFile<HouseholdSnapshot>(name: "snapshot.json", directory: dir)
        let snapshot = HouseholdSnapshot(owner: owner, sections: [.object(["id": .string("s")])], tasks: [], chores: [], events: [], members: [])
        snapshotFile.save(snapshot)
        XCTAssertEqual(snapshotFile.load()?.sections, snapshot.sections)
        file.remove()
        XCTAssertNil(file.load())
    }
}

final class RealtimeProtocolTests: XCTestCase {
    private func message(_ type: String, record: [String: JSONValue]?, old: [String: JSONValue]? = nil) -> JSONValue {
        var data: [String: JSONValue] = ["table": .string("tasks"), "type": .string(type), "schema": .string("public")]
        if let record { data["record"] = .object(record) }
        if let old { data["old_record"] = .object(old) }
        return .object(["event": .string("postgres_changes"), "payload": .object(["data": .object(data)])])
    }
    func testChangeCarriesTheRow() {
        let insert = RealtimeProtocol.change(message("INSERT", record: ["id": .string("a"), "title": .string("חלב")]))
        XCTAssertEqual(insert?.kind, .insert); XCTAssertEqual(insert?.id, "a"); XCTAssertEqual(insert?.removes, false)
        let delete = RealtimeProtocol.change(message("DELETE", record: nil, old: ["id": .string("b")]))
        XCTAssertEqual(delete?.id, "b"); XCTAssertEqual(delete?.removes, true)
        let soft = RealtimeProtocol.change(message("UPDATE", record: ["id": .string("c"), "deleted_at": .string("2026-12-20T10:00:00Z")]))
        XCTAssertEqual(soft?.removes, true)
        XCTAssertNil(RealtimeProtocol.change(message("UPDATE", record: ["title": .string("no id")])))
    }
    func testDeltaUpsertsAndRemovesInOrder() {
        let rows: [JSONValue] = [.object(["id": .string("a"), "v": .number(1)]), .object(["id": .string("b"), "v": .number(1)])]
        let changes = [
            RealtimeChange(table: "tasks", kind: .update, record: .object(["id": .string("a"), "v": .number(2)]), oldRecord: nil),
            RealtimeChange(table: "tasks", kind: .delete, record: nil, oldRecord: .object(["id": .string("b")])),
            RealtimeChange(table: "tasks", kind: .insert, record: .object(["id": .string("c"), "v": .number(1)]), oldRecord: nil),
            RealtimeChange(table: "tasks", kind: .update, record: .object(["id": .string("c"), "v": .number(5)]), oldRecord: nil),
        ]
        let result = RealtimeDelta.apply(changes, to: rows, id: { $0["id"].stringValue ?? "" }, make: { $0 })
        XCTAssertEqual(result.map { $0["id"].stringValue }, ["a", "c"])
        XCTAssertEqual(result.map { $0["v"].doubleValue }, [2, 5])
    }

    func testSocketURLUsesTheRealtimeEndpoint() {
        let url = RealtimeProtocol.socketURL(root: URL(string: "https://abc.supabase.co")!, publicKey: "sb_publishable_x")
        XCTAssertEqual(url?.absoluteString, "wss://abc.supabase.co/realtime/v1/websocket?apikey=sb_publishable_x&vsn=1.0.0")
    }

    func testJoinSubscribesToEveryTableWithTheSessionToken() {
        let join = RealtimeProtocol.join(tables: ["tasks", "sections"], accessToken: "jwt", ref: 3)
        XCTAssertEqual(join["event"], .string("phx_join"))
        XCTAssertEqual(join["topic"], .string(RealtimeProtocol.topic))
        XCTAssertEqual(join["payload"]["access_token"], .string("jwt"))
        XCTAssertEqual(join["payload"]["config"]["postgres_changes"].arrayValue.map { $0["table"].stringValue }, ["tasks", "sections"])
        XCTAssertEqual(RealtimeProtocol.heartbeat(ref: 4)["topic"], .string("phoenix"))
    }

    func testClassifiesIncomingMessages() {
        let topic = JSONValue.string(RealtimeProtocol.topic)
        XCTAssertEqual(RealtimeProtocol.classify(.object(["event": .string("postgres_changes"), "topic": topic])), .change)
        XCTAssertEqual(RealtimeProtocol.classify(.object(["event": .string("phx_reply"), "topic": topic, "payload": .object(["status": .string("ok")])])), .joined)
        XCTAssertEqual(RealtimeProtocol.classify(.object(["event": .string("phx_reply"), "topic": topic, "payload": .object(["status": .string("error")])])), .rejected)
        XCTAssertEqual(RealtimeProtocol.classify(.object(["event": .string("phx_reply"), "topic": .string("phoenix"), "payload": .object(["status": .string("ok")])])), .other)
        XCTAssertEqual(RealtimeProtocol.classify(.object(["event": .string("phx_close"), "topic": topic])), .closed)
    }
}
