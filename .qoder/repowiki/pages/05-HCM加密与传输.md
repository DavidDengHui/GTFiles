# HCM 加密与传输

> 文件: `GTGo/Services/HCM/HCMCrypto.swift`

## 加密体系概述

HCM 云 (hcmcloud.cn) 使用多层加密传输，核心策略为 `dynamic` (ha5) AES-256-CBC。

## 加密参数

| 参数 | 值 | 说明 |
|------|-----|------|
| 算法 | AES-256-CBC | CommonCrypto, PKCS7 填充 |
| 动态密钥 | auth.dk (32字节) | 每次 get_auth 返回 |
| 基础密钥 | `2e35f242a46d67eeb74aabc37d5e5d06` | 回退/旧版 ha 策略 |
| IV | `fedcba0987654321` | 固定 |

## 编码流程: encode(params, dynamicKey)

```
1. JSON.stringify(params) → utf8
2. AES-256-CBC 加密 (key=dynamicKey, iv=fedcba0987654321)
3. base64 编码密文
4. 字符互换: a ↔ 5, ! ↔ a
5. 添加 3 位随机字符前缀
6. 返回 {"hcm_transfer_strategy":"dynamic","hcm_param":result}
```

## 解码流程: decode(body, dynamicKey)

根据 `hcm_transfer_strategy` 分派：

### dynamic / ha5
```
1. 去除 3 位前缀
2. 字符互换: a ↔ 5, ! ↔ a
3. base64 解码
4. AES-256-CBC 解密 (key=dynamicKey, iv=fedcba0987654321)
5. base64 解码内部 JSON
6. JSON.parse
```

### ha / aes / ha4
```
同上，但使用 BASIC_AES_KEY (2e35f242a46d67eeb74aabc37d5e5d06)
```

### hb5
```
同上 dynamic 解密流程，但使用 BASIC_AES_KEY
```

### hb4 / 默认
```
1. 去除 3 位前缀
2. 纯 base64 解码 → JSON (不加密)
```

## 核心加密函数

```swift
private func crypt(_ data: Data, encrypt: Bool, key: String) -> Data? {
    let keyData = key.data(using: .utf8)!
    let iv = "fedcba0987654321".data(using: .utf8)!

    var outLength = 0
    var outData = Data(count: data.count + kCCBlockSizeAES128)

    let status = outData.withUnsafeMutableBytes { outBytes in
        data.withUnsafeBytes { dataBytes in
            iv.withUnsafeBytes { ivBytes in
                keyData.withUnsafeBytes { keyBytes in
                    CCCrypt(
                        encrypt ? CCOperation(kCCEncrypt) : CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress!, kCCKeySizeAES256,
                        ivBytes.baseAddress!,
                        dataBytes.baseAddress!, data.count,
                        outBytes.baseAddress!, outData.count,
                        &outLength
                    )
                }
            }
        }
    }
    guard status == kCCSuccess else { return nil }
    return outData.prefix(outLength)
}
```

## 字符互换

```swift
// encode: a → !  (then separately, a → 5 but actually 5 → a)
// decode: ! → a, 5 → a  (reverse order: first !→a, then a→5)
static func swapEncode(_ s: String) -> String {
    s.replacingOccurrences(of: "a", with: "!")
     .replacingOccurrences(of: "5", with: "a")
}
```

## URL 参数: _HB5_

```swift
static func hb5URL(_ params: [String: String]) -> String {
    let json = JSON.stringify(params)
    let encoded = base64(swapEncode(base64(aes256cbc(json, BASIC_KEY, iv))))
    return "?_HB5_=\(encoded)"
}
```

## 前缀生成

```swift
static func randomPrefix(length: Int = 3) -> String {
    String((0..<length).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
}
```

## 完整请求/响应示例

### 请求 (POST /hcm/api/time.sign.in.meta)

```json
{
  "hcm_transfer_strategy": "dynamic",
  "hcm_param": "ksgvjje8Wdfx7CltgmT4qjnvbm!dhiuT4Hp07bQMJeT1iPhAnLhuHbiiLdmz..."
}
```

### 响应 (hb4 - 纯 base64)

```json
{
  "hcm_transfer_strategy": "hb4",
  "hcm_param": "bBYeyJ1c2VyIjogeyJpZCI6IDE4NTMxMjUsICJjZWxsX3Bob25lIj..."
}
```
→ base64 decode (drop 3 prefix) → `{"user": {"id": 1853125, "dk": "ets1bvjck08..."}}`

### 响应 (dynamic)

```json
{
  "hcm_transfer_strategy": "dynamic",
  "hcm_param": "abcdef... (3 prefix + swapped base64 of AES ciphertext)"
}
```
→ drop 3 → `a→5, !→a` → base64 → AES decrypt → base64 → JSON