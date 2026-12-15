# 考勤模块分析与 API 直连改造记录

> 最后更新：2026-12-15（含完整打卡 API 逆向结果）

## 0. 完整打卡 API（已解密验证）

### 0.1 真实打卡序列（从 Proxyman 抓包解密，2026-12-15）

```
1. POST attend.signin.geocheck.without.regeo
   {latitude, longitude, accuracy, timestamp, hash}
   hash = MD5("\(latitude)\(longitude)\(accuracy)\(timestamp)hcm cloud")  ← 已验证匹配
   → {result: {success, matchtype, timestamp}}

2. POST time.sign.in.field.geo.check   （签到用 time.sign.in.punch.geo.check）
   {position: {lat, lng, accuracy, timestamp, type:0, icon:"icon-location",
               address:<字符串>, latitude, longitude,
               information:{origin_geo:{source:"wechat", coord_type:"gps",
                 location:{lat,lng,accuracy,locate:{lat,lng}}}}, gps:true},
    timestamp}
   → {result: {success, matchtype, timestamp, match_type, hash}}  ← hash 必须回传

3. POST time.sign.in.create
   {model: null, state: "fieldwork_vue"（签到为 "punch_vue"）,
    info: {
      timezone: "Asia/Shanghai", offset_minutes: 480,
      sign_type: "fieldwork"（签到推测为 "punch"）,
      images: "",
      geo_location: <同 position 结构>,
      timestamp,
      check_result: <第 2 步响应的 result 原样>,
      is_match_location: check_result.success,
      match_location: null,
      match_type: check_result.match_type,
      location_address: <地址字符串>,
      description: <外勤事由>,
      hash: <客户端生成的 32 位 hex>
    }}
   → 成功响应: {result: {success: true, id, time_punch_id, address, time, count, ...}}
```

### 0.2 响应加密格式（关键修复）

**新版服务端 dynamic 响应 = 三层结构**：
```
param = 3字符前缀 + swap(b64(b64( AES_CBC(JSON, key=dk, iv="fedcba0987654321") )))
```
解码步骤：
1. 去掉前 3 字符，还原 a/5/! 字符交换（a→5，!→a）
2. base64 解码 → 得到一个 base64 字符串
3. 再次 base64 解码 → AES 密文
4. AES-256-CBC 解密（固定 IV `fedcba0987654321`）→ 直接是 JSON

**旧版格式**（Swift 原有实现）：单层 base64 → AES → base64 包裹的 JSON。
`HCMCrypto.decode` 已同时支持两种格式。

**请求加密**（编码方向，无变化）：
```
param = 3字符前缀 + swap(b64( AES_CBC(b64(JSON), key=dk, iv=固定) ))
```

### 0.3 请求头必需项

- `HKPQZIqe`：瑞数 WAF 每请求 token，URL query 和 request header 各一份
- 仅由浏览器内 WAF JS 生成 → **所有业务 API 必须走 WebView XHR 通道**（client.call/webFetch）
- Cookie：`4IE9a2UzzhgQP`（WAF clearance）、`token`、`wechat_component_..._sso`、`__jsluid_s`

### 0.4 域名确认

| 域名 | 用途 |
|------|------|
| `wxd209e8d8d56cf2bf.hcmcloud.cn` | GT Go 使用（微信 H5 入口，公网可达） |
| `hcm.gzrailway.com.cn` | 生产正式入口（浏览器直接访问可用） |
| `10.160.15.80/hcm/` | 内网版（广铁通 e-mobile 走 VPN） |
| `gtapp.gzrailway.com.cn:7443` | 深信服 aTrust VPN 网关 |

两个公网域名走同一后端与同一套 API 契约。

### 0.5 WebSocket

`wss://<host>/hcm/web_socket/?EIO=4&transport=websocket` 为 socket.io，用于消息推送/在线状态，**与打卡提交无关**。打卡为普通 POST。

## 1. 系统架构

### 1.1 两套入口，同一后端

| 入口 | 域名 | 用途 |
|------|------|------|
| 公网版（微信 H5） | `wxd209e8d8d56cf2bf.hcmcloud.cn` | GT Go 直连此域名 |
| 内网版（广铁通 2.0） | `10.160.15.80/hcm/`（日志）/ `hcm2.guangzh.cr`（抓包） | 泛微 e-mobile 套壳 |

两套入口共享同一 HCM 后端数据，但访问路径和认证方式不同。

### 1.2 广铁通 2.0 架构（泛微 e-mobile 10）

- **Bundle ID**: `com.weaver.emobile10`，版本 10.0.69
- **门户服务器**: `10.160.11.239:8000`（Weaver OA 平台）
- **SSO 服务器**: `10.160.16.193:8000`
- **HCM 服务器**: `10.160.15.80/hcm/`
- **IM 服务器**: `10.160.16.190:6006`
- **安全**: 深信服 Sangfor VPN/审计 SDK
- **地图**: 高德 AMap SDK（含模拟定位检测黑名单）
- **框架**: ecode 混合框架，远程加载 JS bundle 渲染 H5 页面

### 1.3 广铁通打卡导航流程（日志证实）

```
1. 用户点击"考勤打卡"
2. GET /api/secondev/app/identify/setToken?appname=hcm&url=<三层URL编码>
   → 门户服务器颁发 SSO Token
3. GET /hcm/api/auth/login_by_sso?sso=customer_sso&next=<打卡页>&token=<SSO_TOKEN>
   → HCM 设置 Cookie 并重定向
4. 加载打卡页:
   /hcm/v/#/common_model_nav/info?c_model=TimeSignIn&meta_state=punch_vue
   &base_object_str=time.sign.in&model=TimeSignIn&key=time_punch_in&nav_state=vue
5. 页面 JS 渲染 → 用户点击签到/外勤 → JS 发 XHR 提交
```

### 1.4 WebSocket 结论

日志中 `ws://10.160.11.239:8000/api/online/webSocket` 是 Weaver 平台的 **IM/在线状态推送**，与打卡无关。日志显示该连接持续失败但不影响打卡功能。打卡提交走标准 HTTP XHR。

## 2. 关键发现：打卡页 meta_state 差异

| 参数 | GT Go 旧值 | 真实系统值 | 说明 |
|------|-----------|-----------|------|
| meta_state | `fieldwork_vue` | `punch_vue` | punch_vue 是合并页（含签到+外勤 tab） |
| key | `time_field_in` | `time_punch_in` | 对应 punch_vue 的 key |
| caption | `外勤` | `打卡` | 页面标题 |

- `punch_vue`：合并打卡页，包含"打卡"和"外勤"两个 tab
- `fieldwork_vue`：纯外勤页
- 签到用 `punch_vue`，外勤用 `fieldwork_vue`

## 3. API 直连失败根因（Repo Wiki 14-HCM-WAF对抗 确认）

### 3.2 根因

HCM 部署了**瑞数信息 (River Security) Botgate WAF**，三层防护：
1. **$_ts 挑战**：页面加载时 JS 计算 challenge → 生成 clearance cookie
2. **每请求 URL Token (HKPQZIqe)**：前端 JS hook XHR/fetch，为每个请求生成 token 附加到 URL query + header
3. **Clearance Cookies**：必须同步到 URLSession

`callNative()` 走 URLSession，虽然携带了 clearance cookie，但**缺少 HKPQZIqe 每请求 token**（此 token 由 WAF JS 在浏览器内动态生成）。
`client.call()` 走 `webFetch`（WebView 内 XHR），WAF JS 自动 hook 并附加 HKPQZIqe token → 通过。

### 3.3 修复

- `signInSubmit` 从 `callNative` 改为 `client.call()`（WebView XHR 通道）
- 按真实页面序列提交：geoCheck → fieldGeoCheck → create
- `HCMCrypto.decode` 支持新版双层 base64 dynamic 响应
- 打卡页 meta_state 修正：签到 `punch_vue` / 外勤 `fieldwork_vue`

## 4. 抓包分析

### 4.1 Proxyman 抓包结果（2026-12-15，全量解密）

- 导出文件：`/tmp` 附件（2279 条请求，含微信+浏览器+广铁通全操作）
- HCM 域名 `wxd209e8d8d56cf2bf.hcmcloud.cn`：157 条请求，全部成功解密
- 动态密钥 `dk` 从 `get_auth` 响应（hb4 格式）提取，全 session 不变
- 完整打卡三连请求已解密（见第 0 节）

### 4.2 容器数据分析

参考容器路径：`/Users/david/Documents/Work/GT-Files/参考资料/2B659490-2B2E-4B5D-8AE4-BD5695F2A131/`

关键数据：
- **Cookies**: `ETEAMSID=THIRDSSO_...`（SSO 会话），`customer_sso_app5_sso`（SSO token），`token`（JWT）
- **LocalStorage**: ecode 框架配置、HTTP 请求列表（52 个 API 路径）、用户信息
- **用户**: 邓晖，长沙电务段 → 长沙南无线闭塞（分析）工区，工号 201702857
- **租户**: `tclinv4koe`
- **登录方式**: THIRDSSO / openapi
- **应用日志**: `Library/Caches/Logs/` 含完整打卡导航流程

### 4.3 广铁通 Library 数据

路径：`/Users/david/Documents/Work/GT-Files/参考资料/Library/`

- WebKit NetworkCache：113 个缓存 blob（含 JS bundle 和部分 API 响应）
- LocalStorage：3 个 origin（门户、SSO、HCM）
- Cookies：5 个 cookie（内网 IP 域名）

## 5. 代码改动清单

### 5.1 HCMCrypto.swift — decode 修复

- dynamic 响应：双层 base64 + AES(固定 IV) + 直接 JSON
- 保留旧版单层格式兼容
- 请求编码不变

### 5.2 HCMModelService.swift — signInSubmit 重写

- 新签名：`signInSubmit(fieldwork:latitude:longitude:accuracy:address:remark:)`
- 完整三连序列：geoCheck → fieldGeoCheck → create
- 精确 payload：geo_location 嵌套对象、check_result 回传、timezone/offset_minutes
- 新增 `fieldGeoCheck` 和 `geoPayload` 辅助方法
- 签到 sign_type="punch"，外勤 sign_type="fieldwork"
- 保留 5 个 action 的降级链

### 5.3 HCMPunchView — 提交调用更新

- 传入真实 accuracy 和地址
- 网络失败自动回退 DOM 透传

### 5.4 HCMDOMService.swift — punchState URL 修正

- 签到：`meta_state=punch_vue`, `key=time_punch_in`, `caption=打卡`
- 外勤：`meta_state=fieldwork_vue`, `key=time_field_in`, `caption=外勤`

### 5.5 HCMWebEngine.swift — 流量拦截增强

- XHR 拦截：增加请求头捕获
- fetch 拦截：增加 headers 捕获
- WebSocket 拦截：open/send/recv/close/error 全事件
- `capturePunchPage()` / `dumpTraffic(label:)`
- 新增 `submitPasswordLogin`（WebView 表单登录候选通道）

## 6. 测试账号

- 手机号：13107015844
- 密码：见密码管理（不在文档中保存明文）
- 登录方式：密码登录（默认）

## 7. 待验证项

- [ ] signInSubmit 完整三连能否成功提交（需真机）
- [ ] 签到 sign_type="punch" 是否正确（抓包中只有外勤实例）
- [ ] 客户端生成的 hash 是否被服务端接受（32 位随机 hex）
- [ ] wifi check 是否必需（当前实现未调用）
- [ ] 出范围打卡（is_match_location=false）是否正常入库

## 8. 发布记录

| 版本 | 构建号 | 日期 | 内容 |
|------|--------|------|------|
| 2.7.3-beta.57 | 57 | 2026-12-15 | WebSocket 抓包 + punch_vue URL 修正 |
| 2.7.4-beta.59 | 59 | 2026-12-15 | signInSubmit 改 WebView XHR 通道 |
| 2.7.5-beta.60 | 60 | 2026-12-15 | 完整打卡 API 序列 + 响应解密修复 |