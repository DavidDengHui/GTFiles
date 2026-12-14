import Foundation
import CommonCrypto

/// HCM open-api transport envelope ("ha" strategy): AES-256-CBC/PKCS7 over
/// base64(JSON), keyed with the vendor's fixed transfer key.
enum HCMCrypto {
    static let strategy = "ha"
    static let key = Array("2e35f242a46d67eeb74aabc37d5e5d06".utf8)
    static let iv = Array("fedcba0987654321".utf8)

    static func crypt(_ input: [UInt8], encrypt: Bool) -> [UInt8]? {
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

    static func encode(params: [String: Any]) throws -> [String: Any] {
        let json = try JSONSerialization.data(withJSONObject: params, options: [.sortedKeys])
        let b64 = Array(json.base64EncodedString().utf8)
        guard let cipher = crypt(b64, encrypt: true) else { throw HCMError.crypto }
        return [
            "hcm_transfer_strategy": strategy,
            "hcm_param": Data(cipher).base64EncodedString(),
        ]
    }

    static func decode(body: [String: Any]) -> [String: Any]? {
        guard let param = body["hcm_param"] as? String,
              let cipher = Data(base64Encoded: param),
              let plain = crypt([UInt8](cipher), encrypt: false),
              let b64 = String(bytes: plain, encoding: .utf8),
              let json = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { return nil }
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
        case .badResponse: return "服务器返回异常"
        }
    }
}
