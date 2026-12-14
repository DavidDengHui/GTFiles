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
        // form-urlencoded: '+' in base64 must be percent-escaped or the server
        // reads it as a space and the RSA ciphertext is corrupted.
        let formSafe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: formSafe) ?? "")" }
            .joined(separator: "&")
        // The RSA key pair is server-side, keyed by the hcm_login_key_id cookie
        // minted in the web engine; carry it into the native request.
        await client.syncCookies?()
        let response = try await client.postForm("/hcm/login?mode=PWD", body: body)
        #if DEBUG
        HCMClient.dump("pwd_response", ["body": String(data: response.prefix(1200), encoding: .utf8) ?? ""])
        #endif
        if let html = String(data: response, encoding: .utf8), let tip = loginTip(from: html), !tip.isEmpty {
            throw HCMError.server(tip)
        }
        let auth = try await client.fetchAuth()
        guard (auth["employee"] as? [String: Any])?.isEmpty == false else {
            throw HCMError.server("密码登录未生效，请检查账号密码")
        }
        return true
    }

    static func loginTip(from html: String) -> String? {
        guard let range = html.range(of: #"<div class="login-tip"[^>]*>([^<]*)</div>"#, options: .regularExpression) else { return nil }
        let match = html[range]
        guard let open = match.range(of: ">"), let close = match.range(of: "</div>") else { return nil }
        return String(match[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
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
