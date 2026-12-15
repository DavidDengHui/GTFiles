# 考勤模块分析与 API 直连改造记录

> 最后更新：2026-12-15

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
- `fieldwork_vue`：纯外勤页，只有外勤表单
- 签到用 `punch_vue`，外勤用 `fieldwork_vue`（或 punch_vue 切 tab）

## 3. API 直连失败根因

### 3.1 问题

`HCMModelService.signInSubmit()` 使用 `HCMClient.callNative()`（URLSession 直连），被服务器反爬 WAF 拦截返回 412。

### 3.2 根因（Repo Wiki 14-HCM-WAF对抗 确认）

HCM 部署了**瑞数信息 (River Security) Botgate WAF**，三层防护：
1. **$_ts 挑战**：页面加载时 JS 计算 challenge → 生成 clearance cookie
2. **每请求 URL Token (HKPQZIqe)**：前端 JS hook XHR/fetch，为每个请求生成 token 附加到 URL query
3. **Clearance Cookies**：必须同步到 URLSession

`callNative()` 走 URLSession，虽然携带了 clearance cookie，但**缺少 HKPQZIqe 每请求 token**（此 token 由 WAF JS 在浏览器内动态生成）。
`client.call()` 走 `webFetch`（WebView 内 XHR），WAF JS 自动 hook 并附加 HKPQZIqe token → 通过。

### 3.3 修复

将 `signInSubmit` 从 `callNative` 改为 `client.call()`：
- 自动走 WebView XHR 通道
- 自动处理 412 恢复
- 提交前增加 `geoCheck` 前置校验（与网页行为一致）

## 4. 抓包分析

### 4.1 Proxyman 抓包结果（2026-12-15）

- 会话文件：`build/Session_12-15-2026-09-52-13.proxymansessionv2`
- 总流量：1232 条连接，591 条来自 iPhone
- HCM 域名 `wxd209e8d8d56cf2bf.hcmcloud.cn`：157 条 CONNECT 隧道（**HTTPS 未解密**）
- HCM 域名 `hcm2.guangzh.cr`：1 条 GET（502 Bad Gateway）
- **原因**：Proxyman 未对该域名启用 SSL Proxying，或微信/广铁通使用了证书锁定
- **后续**：已在 Proxyman 中启用 HCM 域名的 SSL 代理，需重新抓包

### 4.2 容器数据分析

参考容器路径：`/Users/david/Documents/Work/GT-Files/参考资料/2B659490-2B2E-4B5D-8AE4-BD5695F2A131/`

关键数据：
- **Cookies**: `ETEAMSID=THIRDSSO_...`（SSO 会话），`customer_sso_app5_sso`（SSO token），`token`（JWT）
- **LocalStorage**: ecode 框架配置、HTTP 请求列表（52 个 API 路径）、用户信息
- **用户**: 邓晖，13107015844，长沙电务段 → 长沙南无线闭塞（分析）工区
- **租户**: `tclinv4koe`
- **登录方式**: THIRDSSO / openapi
- **考勤模块**: `attend` 在 appTerminals 中
- **网络日志**: `Documents/netWorklog/` 目录已清空
- **应用日志**: `Library/Caches/Logs/` 含完整打卡导航流程

### 4.3 广铁通 Library 数据

路径：`/Users/david/Documents/Work/GT-Files/参考资料/Library/`

- WebKit NetworkCache：113 个缓存 blob（含 JS bundle 和部分 API 响应）
- LocalStorage：3 个 origin（门户、SSO、HCM）
- IndexedDB：2 个数据库（门户 ecode 数据）
- Cookies：5 个 cookie（内网 IP 域名）

## 5. 代码改动清单

### 5.1 HCMModelService.swift — signInSubmit 重写

- `callNative` → `client.call()`（WebView XHR 通道）
- 新增 `geoCheck` 前置校验
- 保留 4 个 action 的降级尝试链

### 5.2 HCMDOMService.swift — punchState URL 修正

- 签到：`meta_state=punch_vue`, `key=time_punch_in`, `caption=打卡`
- 外勤：`meta_state=fieldwork_vue`, `key=time_field_in`, `caption=外勤`

### 5.3 HCMWebEngine.swift — 流量拦截增强

- XHR 拦截：增加请求头捕获（`setRequestHeader` hook）
- fetch 拦截：增加 headers 捕获
- **WebSocket 拦截**：open/send/recv/close/error 全事件
- 新增 `capturePunchPage()`：导航到 punch_vue 打卡页
- 新增 `dumpTraffic(label:)`：导出 `window.__cap` 到 JSON 文件
- `capturePunchPage` URL 更新为 `punch_vue`

## 6. 测试账号

- 手机号：13107015844
- 密码：Csdwd#123
- 登录方式：密码登录（默认）

## 7. 待验证项

- [ ] signInSubmit 通过 client.call() 能否成功提交签到
- [ ] signInSubmit 通过 client.call() 能否成功提交外勤
- [ ] geoCheck 前置校验是否必要（某些部署可能不需要）
- [ ] punch_vue 页面的 DOM 提取是否正确
- [ ] 外勤事由字段名是否为 remark/reason（需抓包确认）
- [ ] 重新抓包（SSL Proxying 已启用）获取真实 API 参数

## 8. 发布记录

| 版本 | 构建号 | 日期 | 内容 |
|------|--------|------|------|
| 2.7.3-beta.57 | 57 | 2026-12-15 | WebSocket 抓包 + punch_vue URL 修正 |
| 2.7.4-beta.58 | 58 | 2026-12-15 | signInSubmit API 直连修复（待测试） |