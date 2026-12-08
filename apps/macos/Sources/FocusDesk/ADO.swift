import Foundation
import os
import Security

let log = Logger(subsystem: "FocusDesk", category: "ado")

struct WorkItem: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var title: String
    var type: String
    var state: String
    var priority: Int
    var completedWork: Double
    var iteration: String
    var parentId: Int? = nil

    var isActive: Bool { ["Active", "In Progress", "Doing", "Committed"].contains(state) }
    var sprint: String { iteration.split(separator: "\\").last.map(String.init) ?? "" }
}

extension [WorkItem] {
    func sortedForFocus() -> [WorkItem] {
        sorted { a, b in
            if a.isActive != b.isActive { return a.isActive }
            if a.priority != b.priority { return a.priority < b.priority }
            return a.id < b.id
        }
    }
}

enum ADOError: LocalizedError, Equatable {
    case notConfigured
    case unauthorized
    case http(Int, String)
    case network(String)

    var isTransient: Bool {
        switch self {
        case .network: true
        case .http(let status, _): status == 429 || status >= 500
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .notConfigured: String(localized: "Chưa kết nối Azure DevOps. Mở Settings.")
        case .unauthorized: String(localized: "ADO token hết hạn. Cập nhật PAT trong Settings.")
        case .http(let status, let body): "ADO \(status): \(body)"
        case .network(let message): String(localized: "Mất kết nối: \(message)")
        }
    }
}

struct ADOConfig: Sendable {
    var org = "", project = "", team = "", pat = ""
    var isComplete: Bool { !org.isEmpty && !project.isEmpty && !pat.isEmpty }
}

private struct RawItem: Decodable {
    let id: Int
    let fields: Fields

    struct Fields: Decodable {
        let title: String
        let type: String?
        let state: String
        let iteration: String?
        let priority: Int?
        let completedWork: Double?
        let parentId: Int?

        enum CodingKeys: String, CodingKey {
            case title = "System.Title", type = "System.WorkItemType", state = "System.State"
            case iteration = "System.IterationPath", priority = "Microsoft.VSTS.Common.Priority"
            case completedWork = "Microsoft.VSTS.Scheduling.CompletedWork"
            case parentId = "System.Parent"
        }
    }

    var item: WorkItem {
        WorkItem(id: id, title: fields.title, type: fields.type ?? "Task", state: fields.state,
                 priority: fields.priority ?? 4, completedWork: fields.completedWork ?? 0,
                 iteration: fields.iteration ?? "", parentId: fields.parentId)
    }
}

private struct PatchOp<V: Encodable>: Encodable {
    var op = "add"
    let path: String
    let value: V
}

struct ADOClient: Sendable {
    let config: ADOConfig
    var session = ADOClient.session

    // An invalid PAT is redirected to a sign-in page that sets cookies; a stored cookie then masks the next 203.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieStorage = nil
        return URLSession(configuration: c)
    }()

    private static let completedWork = "Microsoft.VSTS.Scheduling.CompletedWork"
    private static let fields = ["System.Title", "System.WorkItemType", "System.State", "System.IterationPath",
                                 "Microsoft.VSTS.Common.Priority", "System.Parent", completedWork]
    private static let wiql = """
        SELECT [System.Id] FROM WorkItems
        WHERE [System.AssignedTo] = @Me AND [System.IterationPath] = @CurrentIteration
        AND [System.State] NOT IN ('Closed', 'Removed', 'Done')
        """

    private func path(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
    private var base: String { "https://dev.azure.com/\(path(config.org))" }

    func myTasks() async throws -> [WorkItem] {
        struct Wiql: Decodable { struct Ref: Decodable { let id: Int }; let workItems: [Ref] }
        let team = config.team.isEmpty ? "" : "/\(path(config.team))"
        let body = try JSONEncoder().encode(["query": Self.wiql])
        let refs = try await send("POST", "\(base)/\(path(config.project))\(team)/_apis/wit/wiql?api-version=7.1",
                                  body: body, as: Wiql.self).workItems
        let mine = try await items(ids: refs.map(\.id))
        // WIQL only returns items assigned to @Me, so a parent PBI owned by someone else must be fetched to group under
        let known = Set(mine.map(\.id))
        let parents = try await items(ids: Set(mine.compactMap(\.parentId)).subtracting(known).sorted())
        return (mine + parents).sortedForFocus()
    }

    private func items(ids: [Int]) async throws -> [WorkItem] {
        struct Batch: Decodable { let value: [RawItem] }
        guard !ids.isEmpty else { return [] }
        var out: [WorkItem] = []
        // the batch endpoint caps at 200 ids per call
        for chunk in stride(from: 0, to: ids.count, by: 200).map({ ids[$0..<min($0 + 200, ids.count)] }) {
            let url = "\(base)/_apis/wit/workitems?ids=\(chunk.map(String.init).joined(separator: ","))"
                + "&fields=\(Self.fields.joined(separator: ","))&errorPolicy=omit&api-version=7.1"
            out += try await send("GET", url, as: Batch.self).value.map(\.item)
        }
        return out
    }

    func addCompletedWork(id: Int, hours: Double) async throws -> WorkItem {
        let current = try await send("GET", "\(base)/_apis/wit/workitems/\(id)?api-version=7.1", as: RawItem.self).item
        return try await patch(id: id, field: Self.completedWork, value: ((current.completedWork + hours) * 100).rounded() / 100)
    }

    func setState(id: Int, state: String) async throws -> WorkItem {
        try await patch(id: id, field: "System.State", value: state)
    }

    private func patch<V: Encodable>(id: Int, field: String, value: V) async throws -> WorkItem {
        let body = try JSONEncoder().encode([PatchOp(path: "/fields/\(field)", value: value)])
        return try await send("PATCH", "\(base)/_apis/wit/workitems/\(id)?api-version=7.1", body: body,
                              contentType: "application/json-patch+json", as: RawItem.self).item
    }

    private func send<T: Decodable>(_ method: String, _ url: String, body: Data? = nil,
                                    contentType: String = "application/json", as type: T.Type) async throws -> T {
        guard config.isComplete else { throw ADOError.notConfigured }
        guard let target = URL(string: url) else { throw ADOError.http(0, "bad url \(url)") }
        var request = URLRequest(url: target, timeoutInterval: 15)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Basic " + Data(":\(config.pat)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")

        var attempt = 0
        while true {
            let started = Date()
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                // ADO answers a bad/expired PAT with 203 + an HTML sign-in page instead of 401
                if status == 401 || status == 203 { throw ADOError.unauthorized }
                if (200..<300).contains(status) {
                    do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ADOError.http(status, "malformed payload: \(error)") }
                }
                let error = ADOError.http(status, String(decoding: data.prefix(300), as: UTF8.self))
                log.error("\(method, privacy: .public) \(url, privacy: .public) -> \(status) in \(Int(Date().timeIntervalSince(started) * 1000))ms, attempt \(attempt)")
                guard error.isTransient, attempt < 2 else { throw error }
            } catch let error as URLError {
                log.error("\(method, privacy: .public) \(url, privacy: .public) network error, attempt \(attempt): \(error.localizedDescription, privacy: .public)")
                guard attempt < 2 else { throw ADOError.network(error.localizedDescription) }
            }
            try await Task.sleep(for: .seconds(1 << attempt))
            attempt += 1
        }
    }
}

enum Keychain {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "FocusDesk", kSecAttrAccount as String: "ADO_PAT"]
    }

    static func read() -> String {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String) {
        SecItemDelete(item as CFDictionary)
        guard !value.isEmpty else { return }
        var query = item
        query[kSecValueData as String] = Data(value.utf8)
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess { log.error("Keychain save failed: \(status)") }
    }
}
