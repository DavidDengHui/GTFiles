# HCM DOM 服务

> 文件: `GTGo/Services/HCM/HCMDOMService.swift`

## 概述

DOM 桥接操作层，通过 HCMWebEngine 的隐藏 WKWebView 与 HCM 网页交互，提取/操作 DOM 元素。用于日历解析、打卡状态读取、申请提交、头像上传等。

## 核心方法

### hb5()

获取 hb5 编码的 URL 参数。

### listURL / listRows

```swift
func listURL(_ feature: HCMFeature) -> String
func listRows(_ feature: HCMFeature) async throws -> [[String]] {
    // waitTokens: ["查看流程", "暂无", "没有找到", "审批"]
    // 提取 .hc-list-item innerText 按行分割
}
```

### calendar(date:)

```swift
func calendar(date: Date) async throws -> CalendarData {
    // 两次 extractDOM 合并:
    // 1. 月初日期 → 月网格 (日期状态标记)
    // 2. 今天 → 今日卡片 (排班/打卡/休假/出差/加班)
    // sections 按标记分割:
    //   今日考勤 / 今日排班 / 打卡记录 / 休假记录 / 出差记录 / 加班记录 / 刷新
}
```

### punchState(fieldwork:preJS:)

```swift
func punchState(fieldwork: Bool, preJS: String? = nil) async throws -> PunchState {
    // 读取打卡页面状态:
    // - 当前位置/地址
    // - 打卡时间
    // - 打卡类型
    // - 是否在范围内
}
```

### submitPunch(fieldwork:reason:latitude:longitude:)

```swift
func submitPunch(fieldwork: Bool, reason: String, latitude: Double, longitude: Double) async throws -> String {
    // 1. setGeolocationOverride(lat:lng:) → localStorage
    // 2. punchState(fieldwork:preJS:) → 读取当前状态
    // 3. 填充 textarea (外勤事由)
    // 4. 点击 .el-button--primary (提交按钮)
    // 5. 返回服务器响应文本
}
```

### openApply(kind:)

```swift
func openApply(kind: ApplyKind) async throws -> FormData {
    // 点击 "补签申请" / "请假申请" / "出差申请" 按钮
    // 读取 input/textarea/select + label
    // 返回表单字段定义
}
```

### submitApply(values:submitText:)

```swift
func submitApply(values: [String: String], submitText: String) async throws -> String {
    // 填充表单字段
    // 点击提交按钮 (submitText)
    // 返回结果
}
```

### uploadAvatar(fileURL:)

```swift
func uploadAvatar(fileURL: URL) async throws -> Bool {
    // 1. 读取图片文件为 Data
    // 2. 创建 DataTransfer File 对象
    // 3. 注入 input[type=file] 元素
    // 4. 触发 change 事件
    // 5. 等待上传完成
}
```

## 地点服务 (HCMModelService)

### nearbyPlaces(latitude:longitude:)

```swift
func nearbyPlaces(lat: Double, lng: Double) async -> [Place] {
    // 高德 /v3/geocode/regeo
    // key 从 auth.company_setting.MAP_SERVICE_CONFIG.base_setting.amap_key
}
```

### searchPlaces(keyword:city:)

```swift
func searchPlaces(keyword: String, city: String) async -> [Place] {
    // 高德 /v3/place/text
    // 例: keyword="长沙南站", city="长沙"
}
```

### reverseGeocode(latitude:longitude:)

```swift
func reverseGeocode(lat: Double, lng: Double) async -> String {
    // 高德逆地理编码 → 地址字符串
}
```

## 数据模型

### CalendarData

```swift
struct CalendarData {
    let monthGrid: [[DayCell]]     // 月视图网格
    let todayCard: TodayCard       // 今日详情
    let sections: [Section]        // 各记录段
}

struct DayCell {
    let date: Date
    let status: DayStatus          // 正常/异常/休息/...
    let hasRecord: Bool
}

struct TodayCard {
    let shift: String?             // 排班
    let punchRecords: [String]     // 打卡记录
    let leaveRecords: [String]     // 休假记录
    let tripRecords: [String]      // 出差记录
    let overtimeRecords: [String]  // 加班记录
}
```

### PunchState

```swift
struct PunchState {
    let address: String
    let latitude: Double
    let longitude: Double
    let inRange: Bool
    let time: String
}
```

### FormData

```swift
struct FormData {
    let fields: [FormField]        // 表单字段定义
    let submitText: String         // 提交按钮文本
}

struct FormField {
    let label: String
    let type: FieldType            // input/textarea/select/date
    let options: [String]?         // select 选项
    let required: Bool
}
```