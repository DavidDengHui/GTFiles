# 第三方组件声明

## idevice（MIT）
位置模拟（DVT/RemotePairing）使用预编译 Rust 静态库 `Vendor/idevice`。
上游：https://github.com/jkcoxson/idevice （固定提交见 `Vendor/idevice/SOURCE.md`），MIT。
另含 Aurora Location / Locus 的 MIT 代码（见 `Vendor/idevice/LICENSE.idevice.txt` 与 `LICENSES.txt`）。

## Blink（MIT）
「位置」Tab 移植自 Blink（闪现）/ FakeLocation：
- 上游：https://github.com/DavidDengHui/FakeLocation （MIT）

## hotd0g / WQ Files（GPL-3.0-or-later）
备用沙箱访问通道 hotd0g 移植自 WQ Files 的 hotd0g 实现：
- WQ Files：https://github.com/kolbicz/WQFiles （GPL-3.0-or-later）
- hotd0g 原始 PoC：Simon Münch (lostfnm)，https://github.com/lostfnm/hotd0g （GPL-3.0-or-later）
- 相关文件：`GTGo/Sandbox/Hotdog.h`、`GTGo/Sandbox/Hotdog.m`、`GTGo/Sandbox/HotdogShim.h`
- 该组件以 GPL-3.0-or-later 分发；GTGo 源码公开发布于 https://github.com/DavidDengHui/GTGo
  （含上述修改后的同源文件），满足 GPL 对源码可获得性的要求。完整 GPL-3.0 文本见
  https://www.gnu.org/licenses/gpl-3.0.txt

## worse_query（sandbox escape）
`GTGo/Sandbox/SandboxEscape.m` 的沙箱逃逸思路来自 forcequitOS 的 worse_query。
