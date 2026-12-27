import Foundation
import Security
import CryptoKit

enum KeyStore {
    static func query(_ account: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "app.lumodeer.chat.ios") + ".vault",
         kSecAttrAccount as String:account]
    }

    static func get(_ account: String) throws -> Data? {
        var options = query(account)
        options[kSecReturnData as String] = true
        options[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(options as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else {
            throw AppError("无法读取钥匙串，请先解锁设备并检查应用签名。")
        }
        return bytes
    }

    static func put(_ account: String, _ bytes: Data?) throws {
        var options = query(account)
        let status: OSStatus
        if let bytes {
            let fields: [String:Any] = [
                kSecValueData as String:bytes,
                kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            var code = SecItemUpdate(options as CFDictionary,fields as CFDictionary)
            if code == errSecItemNotFound {
                options.merge(fields) { _, new in new }
                code = SecItemAdd(options as CFDictionary,nil)
            }
            status = code
        } else {
            status = SecItemDelete(options as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw AppError("钥匙串写入失败，请检查应用签名。") }
    }

    static func apiKey(_ id: UUID) throws -> String {
        guard let bytes = try get(id.uuidString) else { return "" }
        return String(decoding:bytes, as:UTF8.self)
    }
}

enum Disk {
    static func url() throws -> URL {
        var directory = try FileManager.default.url(for:.applicationSupportDirectory, in:.userDomainMask,
                                                      appropriateFor:nil, create:true)
            .appendingPathComponent("Lumo",isDirectory:true)
        try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("library.v1")
    }

    private static func encryptionKey(create: Bool) throws -> SymmetricKey {
        if let data = try KeyStore.get("library-v1") { return SymmetricKey(data:data) }
        guard create else { throw AppError("本机解密密钥不可用，已停止写入。") }
        let key = SymmetricKey(size:.bits256)
        try KeyStore.put("library-v1",key.withUnsafeBytes { Data($0) })
        return key
    }

    static func load() throws -> Library {
        let file = try url()
        guard FileManager.default.fileExists(atPath:file.path) else { return Library() }
        let box = try AES.GCM.SealedBox(combined:Data(contentsOf:file))
        let data = try AES.GCM.open(box, using:encryptionKey(create:false))
        return try JSONDecoder().decode(Library.self,from:data)
    }

    // Serialize snapshots and transactional writes on one FIFO queue. A slow
    // autosave cannot finish after a later delete, settings change or key update.
    private static let writer = DispatchQueue(label:"ChatAPI.library.writer",qos:.utility)

    static func saveLater(_ snapshot: Library,failed: @escaping @MainActor (String) -> Void) {
        writer.async {
            do { try write(snapshot) }
            catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { failed(message) }
            }
        }
    }

    static func save(_ library: Library) throws {
        try writer.sync { try write(library) }
    }

    private static func write(_ library: Library) throws {
        let file = try url()
        let key = try encryptionKey(create:!FileManager.default.fileExists(atPath:file.path))
        let data = try JSONEncoder().encode(library)
        guard data.count <= 100 * 1024 * 1024 else { throw AppError("历史记录超过 100 MB，请清理含大附件的聊天再保存。") }
        guard let box = try AES.GCM.seal(data, using:key).combined else { throw AppError("无法加密本机数据。") }
        try box.write(to:file, options:[.atomic,.completeFileProtection])
    }
}
