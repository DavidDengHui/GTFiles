import Foundation
import CommonCrypto

/// HCM open-api transport envelope ("ha" strategy): AES-256-CBC/PKCS7 over
/// base64(JSON), keyed with the vendor's fixed transfer key.
enum HCMCrypto {
    static let strategy = "ha"
    static let key = Array("2e35f242a46d67eeb74aabc37d5e5d06".utf8)
    static let iv = Array("fedcba0987654321".utf8)

    static func crypt(_ input: [UInt8], encrypt: Bool, key: [UInt8] = Self.key) -> [UInt8]? {
        let outCapacity = input.count + kCCBlockSizeAES128 * 2
        var out = [UInt8](repeating: 0, count: outCapacity)
        var moved = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            key, key.count, iv,
            input, input.count,
            &out, outCapacity, &moved
        )
        guard status == kCCSuccess else { return nil }
        return Array(out.prefix(moved))
    }

    static func encode(params: [String: Any], dynamicKey: String? = nil) throws -> [String: Any] {
        let json = try JSONSerialization.data(withJSONObject: params, options: [.sortedKeys])
        let b64 = json.base64EncodedString()
        let prefix = String((0..<3).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".randomElement()! })
        if let dynamicKey, !dynamicKey.isEmpty {
            guard let cipher = crypt(Array(b64.utf8), encrypt: true, key: Array(dynamicKey.utf8)) else { throw HCMError.crypto }
            let swapped = Data(cipher).base64EncodedString()
                .replacingOccurrences(of: "a", with: "!")
                .replacingOccurrences(of: "5", with: "a")
            return ["hcm_transfer_strategy": "dynamic", "hcm_param": prefix + swapped]
        }
        return ["hcm_transfer_strategy": "base64", "hcm_param": prefix + b64]
    }

    /// Server may answer with any transfer strategy; the base64 family carries
    /// a 3-char random prefix, the "5" variants swap a/5 and a/! characters.
    /// The current HCM deployment answers "dynamic" with DOUBLE base64:
    /// prefix + b64(b64(AES(JSON))) using the fixed IV. Older builds used a
    /// single base64 layer wrapping b64(JSON); both are accepted here.
    static func decode(body: [String: Any], dynamicKey: String? = nil) -> [String: Any]? {
        guard let strategy = (body["hcm_transfer_strategy"] as? String)?.lowercased(),
              var param = body["hcm_param"] as? String else { return nil }
        var json: Data?
        switch strategy {
        case "ha", "aes", "ha4":
            if let cipher = Data(base64Encoded: param),
               let out = crypt([UInt8](cipher), encrypt: false),
               let b64 = String(bytes: out, encoding: .utf8) {
                json = Data(base64Encoded: b64)
            }
        case "ha5":
            param = String(param.dropFirst(3))
                .replacingOccurrences(of: "a", with: "5")
                .replacingOccurrences(of: "!", with: "a")
            if let cipher = Data(base64Encoded: param),
               let out = crypt([UInt8](cipher), encrypt: false),
               let b64 = String(bytes: out, encoding: .utf8) {
                json = Data(base64Encoded: b64)
            }
        case "dynamic":
            guard let key = dynamicKey else { return nil }
            let restored = String(param.dropFirst(3))
                .replacingOccurrences(of: "a", with: "5")
                .replacingOccurrences(of: "!", with: "a")
            guard let layer1 = Data(base64Encoded: restored) else { return nil }
            // Current format: double base64 → AES(fixed IV) → direct JSON
            if let layer2 = Data(base64Encoded: layer1),
               let out = crypt([UInt8](layer2), encrypt: false, key: Array(key.utf8)),
               let obj = try? JSONSerialization.jsonObject(with: Data(out)) as? [String: Any] {
                return obj
            }
            // Legacy format: single base64 → AES → base64-wrapped JSON
            if let out = crypt([UInt8](layer1), encrypt: false, key: Array(key.utf8)),
               let b64 = String(bytes: out, encoding: .utf8),
               let decoded = Data(base64Encoded: b64),
               let obj = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any] {
                return obj
            }
            return nil
        case "hb5":
            let b64 = String(param.dropFirst(3))
                .replacingOccurrences(of: "a", with: "5")
                .replacingOccurrences(of: "!", with: "a")
            json = Data(base64Encoded: b64)
        default:
            json = Data(base64Encoded: String(param.dropFirst(3)))
        }
        guard let json, let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return obj
    }
}

enum HCMError: LocalizedError {
    case crypto
    case blocked
    case notLoggedIn
    case server(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .crypto: return "数据加解密失败"
        case .blocked: return "站点安全校验未通过，请重试"
        case .notLoggedIn: return "登录已失效，请重新登录"
        case .server(let msg): return msg
        case .badResponse: return "接口未开放或返回异常（此部署可能不支持该功能）"
        }
    }
}
