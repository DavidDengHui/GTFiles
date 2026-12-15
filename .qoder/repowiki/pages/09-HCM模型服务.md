# HCM 模型服务

> 文件: `GTGo/Services/HCM/HCMModelService.swift`

## 概述

HCM 模型 API 服务层，提供模型元数据查询、列表数据获取、打卡提交、地点搜索等功能。

## 模型查询

### meta(bizType:)

```swift
func meta(bizType: String) async throws -> ModelMeta {
    // POST /hcm/api/hcm.model.meta
    // params: {biz_type: bizType}
    // 返回模型字段定义
}
```

### list(bizType:state:stateParams:)

```swift
func list(bizType: String, state: String? = nil, stateParams: [String: String]? = nil) async throws -> [[String: Any]] {
    // POST /hcm/api/hcm.model.list
    // params: {biz_type, state, state_params}
    // 返回模型记录列表
}
```

## 考勤记录

### attendRecords(date:)

```swift
func attendRecords(date: Date) async throws -> [AttendanceRecord] {
    // POST /hcm/api/time.sign.in.meta
    // 获取指定日期的考勤记录
}
```

### shift(date:)

```swift
func shift(date: Date) async throws -> ShiftInfo {
    // POST /hcm/api/time.schedule.get.employee.datetime.shift
    // 获取排班信息
}
```

## 打卡提交

### signInSubmit(info:)

```swift
func signInSubmit(info: [String: Any]) async throws -> Any {
    // 1. geoCheck 前置校验（与网页行为一致）
    // 2. 通过 client.call()（WebView XHR 通道）提交
    //    而非 callNative（URLSession），因为瑞数 WAF 的
    //    HKPQZIqe 每请求 token 只由浏览器 JS hook 附加
    let candidates = [
        "time.sign.in.create",
        "workflow.instance.create.and.start.v3",
        "hcm.model.create",
        "time.sign.in.submit",
        "attend.signin.create"
    ]
    // 对每个 candidate:
    //   client.call(action, ["model": "TimeSignIn", "info": info])
    //   成功 → 返回解码结果
    //   HCMError.blocked → recover() → 继续下一个
    //   其他错误 → 继续下一个
    // 全部失败 → 抛出 last error → UI 层 DOM 回退
}
```

### SignInInfo

```swift
struct SignInInfo {
    let employee_id: String
    let date: String           // yyyy-MM-dd
    let sign_type: String      // "签到" 或 "外勤"
    let latitude: Double
    let longitude: Double
    let geo_location: String   // 地址描述
    let address: String        // 详细地址
    let remark: String?        // 备注
    let reason: String?        // 外勤事由
}
```

## 地点搜索

### Place

```swift
struct Place {
    let name: String           // POI 名称
    let address: String        // 地址
    let latitude: Double
    let longitude: Double
    let distance: Double?      // 距离 (米)
}
```

### searchPlaces(keyword:city:)

```swift
func searchPlaces(keyword: String, city: String) async -> [Place] {
    // 高德 /v3/place/text
    // key: auth.company_setting.MAP_SERVICE_CONFIG.base_setting.amap_key
    // 例: keyword="长沙南站", city="长沙"
}
```

### nearbyPlaces(latitude:longitude:)

```swift
func nearbyPlaces(lat: Double, lng: Double) async -> [Place] {
    // 高德 /v3/geocode/regeo
    // extensions=all → 附近 POI
}
```

### reverseGeocode(latitude:longitude:)

```swift
func reverseGeocode(lat: Double, lng: Double) async -> String {
    // 高德逆地理编码
    // 返回格式化地址
}
```

## API 端点汇总

| 端点 | 方法 | 用途 |
|------|------|------|
| `/hcm/api/hcm.model.meta` | POST | 模型元数据 |
| `/hcm/api/hcm.model.list` | POST | 模型列表 |
| `/hcm/api/time.sign.in.meta` | POST | 考勤元数据 |
| `/hcm/api/time.sign.in.get.create.info` | POST | 打卡创建信息 |
| `/hcm/api/time.schedule.get.employee.datetime.shift` | POST | 排班查询 |
| `/hcm/api/time.emp.profile.by.date` | POST | 员工日档案 |
| `/hcm/api/time.parameters.setting.get.data.by.key` | POST | 参数配置 |
| `/hcm/api/time.sign.in.create` | POST | 打卡提交 (候选1) |
| `/hcm/api/workflow.instance.create.and.start.v3` | POST | 工作流提交 (候选2) |
| `/hcm/api/hcm.model.create` | POST | 模型创建 (候选3) |
| `/hcm/api/time.sign.in.submit` | POST | 打卡提交 (候选4) |
| `/hcm/api/attend.signin.create` | POST | 签到创建 (候选5) |
| `/hcm/web_socket/` | WebSocket | 提交/取消 (疑似) |
| `/hcm/api/auth/get_auth` | GET | 认证信息 (dk, user) |
| `/hcm/api/hcm.workbench.home.page.list` | POST | 工作台首页 |
| `/hcm/api/message.unread.count` | POST | 未读消息数 |
| `/hcm/api/hcm.menu.style.setting.my` | POST | 菜单样式 |
| `/hcm/api/get_template` | POST | 模板获取 |
| `/hcm/api/language/get_language` | GET | 语言设置 |
| `/hcm/api/auth/get_customer_css` | GET | 自定义CSS |
| `/hcm/img?index=<photo>&size=128` | GET | 头像图片 |

## 高德 API

| 端点 | 用途 |
|------|------|
| `/v3/geocode/regeo` | 逆地理编码 + 附近 POI |
| `/v3/place/text` | POI 关键词搜索 |
| `/v3/iasdkauth` | SDK 鉴权 |

Key 来源: `auth.company_setting.MAP_SERVICE_CONFIG.base_setting.amap_key`