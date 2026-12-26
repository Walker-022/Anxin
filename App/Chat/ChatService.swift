import Foundation
import Security
import SwiftData
import SwiftUI

@Model
final class ChatMessage {
    var token: UUID
    var date: Date
    var question: String
    var answer: String?
    var online: Bool

    init(question: String, online: Bool) {
        token = UUID()
        date = Date()
        self.question = question
        self.online = online
    }
}

@Model
final class ChatMemory {
    var token: UUID
    var updated: Date
    var text: String

    init(text: String) {
        token = UUID()
        updated = Date()
        self.text = text
    }
}

enum ChatFailure: LocalizedError {
    case keychain, noKey, rejectedKey, limit, invalidReply, unavailable, connection, timeout, storage

    var errorDescription: String? {
        switch self {
        case .keychain: return "无法访问钥匙串，请解锁设备后重试。"
        case .noKey: return "未找到 API 密钥，请重新配置或切换为离线模式。"
        case .rejectedKey: return "密钥无效或无权访问此模型，请检查对话设置和账户权限。"
        case .limit: return "请求过于频繁或 API 额度不足。请检查账户用量或稍后重试。"
        case .invalidReply: return "没有收到可显示的回复，请稍后重试。"
        case .unavailable: return "在线服务暂时无法完成请求，可切换到离线模式。"
        case .connection: return "连接失败，请检查网络或切换到离线模式。"
        case .timeout: return "等待回复超时，请稍后重试。重试可能产生新的费用。"
        case .storage: return "对话数据未能保存，请检查可用空间后重试。"
        }
    }
}

enum ChatKey {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Anxin") + ".chat",
            kSecAttrAccount as String: "openai"
        ]
    }

    static func read() throws -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw ChatFailure.keychain
        }
        return key
    }

    static func save(_ key: String) throws {
        let updates: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(updates) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ChatFailure.keychain }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ChatFailure.keychain }
    }
}

private final class NoChatRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ChatService {
    static func reply(to payload: ChatLogic.Request) async throws -> String {
        try Task.checkCancellation()
        guard let key = try ChatKey.read() else { throw ChatFailure.noKey }
        guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else {
            throw ChatFailure.unavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 60
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoChatRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let data: Data
        let response: URLResponse
        do {
            try Task.checkCancellation()
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw ChatFailure.timeout
        } catch {
            throw ChatFailure.connection
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            guard let result = try? JSONDecoder().decode(ChatLogic.Response.self, from: data),
                  let message = result.text else { throw ChatFailure.invalidReply }
            return message
        case 401, 403: throw ChatFailure.rejectedKey
        case 429: throw ChatFailure.limit
        default: throw ChatFailure.unavailable
        }
    }
}

@MainActor
enum ChatPrivacy {
    static let onlineKey = "chat.useOnline"

    static func reset() throws {
        ChatSession.shared.cancel()
        ChatSession.shared.errorText = nil
        UserDefaults.standard.removeObject(forKey: onlineKey)
        try ChatKey.delete()
    }
}

@MainActor
final class ChatSession: ObservableObject {
    static let shared = ChatSession()
    @Published private(set) var waitingFor: UUID?
    @Published var errorText: String?
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        waitingFor = nil
    }

    func send(_ question: String, retry: ChatMessage?, request: ChatLogic.Request?,
              memory: [String], context: ModelContext) -> Bool {
        guard waitingFor == nil else { return false }
        let message = retry ?? ChatMessage(question: question, online: request != nil)
        if retry == nil { context.insert(message) }
        message.online = request != nil
        if request == nil {
            message.answer = ChatLogic.offline(question: question, memories: memory)
        }
        guard save(context) else { return false }
        guard let request else { return true }
        let token = message.token
        waitingFor = token
        task = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.waitingFor = nil
                    self?.task = nil
                }
            }
            do {
                let answer = try await ChatService.reply(to: request)
                guard !Task.isCancelled, self?.waitingFor == token, message.modelContext != nil else { return }
                message.answer = answer
                self?.save(context)
            } catch {
                guard !Task.isCancelled, self?.waitingFor == token else { return }
                self?.errorText = (error as? ChatFailure ?? .unavailable).localizedDescription
            }
        }
        return true
    }

    @discardableResult
    func save(_ context: ModelContext) -> Bool {
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            errorText = ChatFailure.storage.localizedDescription
            return false
        }
    }
}
