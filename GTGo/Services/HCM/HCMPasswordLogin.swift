import Foundation
import CryptoKit
import Security

/// Native password login: SHA1 then RSA(PKCS#1 v1.5) with the per-page public
/// key, submitted as a form POST to /hcm/login?mode=PWD.
enum HCMPasswordLogin {
    static func login(mobile: String, password: String, publicKeyBase64: String) async throws -> Bool {
        let client = HCMClient.shared
        guard let key = Data(base64Encoded: publicKeyBase64) else { throw HCMError.server("登录密钥获取失败") }
        let sha = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let encrypted = rsaEncrypt(sha, publicKey: key) else { throw HCMError.crypto }
        let fields = [
            "mobile": mobile,
            "password": encrypted,
            "transfer_strategy": "RSA",
            "encrypt": "true",
            "env": "",
            "agreement": "agree",
        ]
        let body = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")
        try await client.postForm("/hcm/login?mode=PWD", body: body)
        let auth = try await client.fetchAuth()
        return ((auth["employee"] as? [String: Any])?.isEmpty == false)
    }

    static func publicKey(from html: String) -> Data? {
        guard let range = html.range(of: #"hcm_login_public_key\s*=\s*"[^"]+""#, options: .regularExpression) else { return nil }
        let match = html[range]
        guard let start = match.firstIndex(of: "\""), let end = match.lastIndex(of: "\""), start < end else { return nil }
        let b64 = String(match[match.index(after: start)..<end])
        return Data(base64Encoded: b64)
    }

    static func rsaEncrypt(_ text: String, publicKey der: Data) -> String? {
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: 2048,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else { return nil }
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(text.utf8) as CFData, &error) else { return nil }
        return (cipher as Data).base64EncodedString()
    }
}
