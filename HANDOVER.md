# SkyWallpaper 交接文档

> 最后更新：2026-12-14　版本：0.3（未签名，本地自编译）
> 测试环境：macOS 13+ / Apple Silicon（支持 Retina 内置屏 + 外接多屏）

---

## 1. 这是什么

一个 macOS 动态壁纸 App：把一片「实时天空」铺在桌面壁纸层上（在系统壁纸之上、桌面图标之下），画面由真实天文和天气驱动。

- 太阳/月亮按经纬度和当前时刻计算真实位置，有月相、大气折射
- 云是程序化生成的，分两层（高卷云 + 低积云），有视差和地平线透视压缩
- 接 Open-Meteo 实时天气：云量、降水、能见度、风速风向
- 雨、雪、雾都有，风向决定雨丝倾角
- 锁屏界面显示最近一次的快照（系统壁纸）

---

## 2. 位置总表

| 内容 | 路径 |
|---|---|
| **安装好的 App** | `/Applications/SkyWallpaper.app` |
| **源码目录** | 本仓库根目录（`./`） |
| 运行日志/设置 | `defaults read local.sky.wallpaper` |
| 锁屏快照 | `~/Library/Application Support/SkyWallpaper/snapshot-*.jpg` |

⚠️ **App 读的是自己包内的 `Contents/Resources/sky.html`，不是源码目录那份。** 改完源码必须重新打包安装才生效。

---

## 3. 常用操作

### 启动 / 停止

```bash
open -a /Applications/SkyWallpaper.app     # 启动
osascript -e 'tell application "SkyWallpaper" to quit'   # 退出（会恢复原壁纸）
```

菜单栏右上角有「太阳+地平线」图标，所有开关都在里面。

### 改完代码重新打包安装

```bash
./build.sh
rm -rf /Applications/SkyWallpaper.app
cp -R SkyWallpaper.app /Applications/
open -a /Applications/SkyWallpaper.app
```

编译只需要 Command Line Tools，**不用装 Xcode**。

---

## 4. 文件清单

### 源码目录 `wallpaper/app/`

| 文件 | 大小 | 作用 | 常改吗 |
|---|---|---|---|
| `main.swift` | ~26 KB | App 主体：多屏宿主、菜单、偏好设置窗口、天气容错与重试、锁屏快照、休眠/锁屏/电池省电 | 改行为时 |
| `sky.html` | ~38 KB | **渲染器本体**：WebGL 实时天空/体积感双层云/3D 球面月相与地照/真实亮星表与银道银河/菲涅尔海面 + Canvas 2D 雨雪雷暴层 | 改画面时 |
| `build.sh` | 0.6 KB | `-target arm64-apple-macos13.0` 编译 + 打包 + ad-hoc 签名 | 很少 |
| `Info.plist` | 0.7 KB | Bundle 信息（图标、LSUIElement、最低版本 13.0） | 很少 |
| `AppIcon.icns` | 816 KB | 应用图标（10 个尺寸） | 换图标时 |
| `icon.html` | 3.5 KB | 图标设计稿（Canvas 绘制） | 换图标时 |
| `icon-1024.png` | 309 KB | 图标源图 | — |
| `AppIcon.iconset/` | — | iconset 中间产物 | — |
| `SkyWallpaper.app` | — | 编译产物（未安装的那份） | 自动生成 |

### 测试渲染图（可删）

`final-sunset.png`、`final-night.png`、`t2-sunset.png`、`w2-overcast.png` —— 开发过程中的效果样张。

### App 包内部

```
/Applications/SkyWallpaper.app/Contents/
├── Info.plist
├── MacOS/SkyWallpaper          ← 可执行文件
├── Resources/sky.html          ← 渲染器副本
├── Resources/AppIcon.icns
└── _CodeSignature/             ← ad-hoc 签名
```

---

## 5. 架构

```
┌─────────────────────────────────────────────┐
│ SkyWallpaper.app (Swift, LSUIElement)       │
│  ├─ 每块屏幕一个无边框窗口                   │
│  │    level = desktopWindow + 1 = -2147483622│
│  │    ignoresMouseEvents = true              │
│  └─ 窗口内嵌 WKWebView                       │
│       └─ 加载 Resources/sky.html             │
│            ├─ 天空画布   1 帧/秒（渐变/云/日月/星）│
│            └─ 水面画布   60 帧/秒（反光/雨/雪）   │
└─────────────────────────────────────────────┘
        │                    │
        │                    └─ 每 15 分钟请求 Open-Meteo
        └─ 每 10 分钟把画面导出 JPEG 设为系统壁纸（锁屏用）
```

### 为什么用两个画布

- 天空变化慢（太阳每分钟只走 0.25°），1 帧/秒足够，省电
- 水面波纹和雨雪必须 60 帧才不卡，单独一块透明画布叠在上面

---

## 6. 功能状态

| 功能 | 状态 | 备注 |
|---|---|---|
| 桌面层窗口（墙纸之上、图标之下） | ✅ | 已目视验证 |
| 真实太阳/月亮位置 | ✅ | NOAA 算法 + 大气折射 |
| 月相 | ✅ | 由日月光角计算 |
| 银河 | ✅ | 按银心实时方位 |
| 程序化云（两层 + 视差） | ✅ | 周期噪声可无缝滚动 |
| 地平线透视压缩 | ✅ | 烘焙进贴图 |
| 海面反光/碎光 | ✅ | 独立 60fps 层 |
| 天气（云量/雨/雪/雾/风） | ✅ | Open-Meteo，15 分钟更新 |
| 雨丝随真实风向倾斜 | ✅ | 风速 0~14 m/s 映射 0~20° |
| 雪花随机飘落 | ✅ | 每片独立速度+摆动 |
| 一天 11 档暮光配色 | ✅ | -18° ~ +60° |
| 正午自动压暗 | ✅ | 避免刺眼 |
| 多屏 | ✅ | 每屏独立窗口，各自渲染 |
| 锁屏快照 | ✅ | canvas 导出 JPEG → 系统壁纸 |
| 退出恢复原壁纸 | ✅ | 启动时记住，退出时还原 |
| 开机自启 | ⚠️ | 开关在菜单里，需把 App 放 /Applications |
| 城市切换 | ✅ | 六个城市 |
| 预览时刻 / 预览天气 | ✅ | 调试用，会持久化 |

---

## 7. 关键技术点（踩过的坑，别忘）

### 7.1 窗口层级

```swift
window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
// = -2147483622
```

实测层级表（macOS 26）：

| 层级 | 内容 |
|---|---|
| -2147483626 | Window Server backdrop |
| -2147483625 | 系统墙纸 |
| **-2147483622** | **我们的窗口** |
| -2147483603 | 访达桌面图标 / 小组件 |
| 0 | 普通 App 窗口 |

### 7.2 必须关掉 WebKit 的遮挡检测 ⚠️

桌面层窗口会被 WebKit 判定为"不可见"，导致 **requestAnimationFrame 完全冻结、画面不合成**（表现为黑屏，但页面 JS 其实还活着，setInterval 照跑）。

```swift
web.perform(Selector(("_setWindowOcclusionDetectionEnabled:")), with: NSNumber(value: false))
```

私有 API，本机自用可接受。**这是整个项目最关键的一行代码。**

### 7.3 CGWindowList 的 onscreen 标志不可信

负层级窗口即使肉眼可见，`kCGWindowIsOnscreen` 也恒为 false，且不在 onscreen 列表里。别用它判断"有没有显示"。

### 7.4 禁止 App Nap

后台 accessory app 会被系统降频，用 `ProcessInfo.beginActivity` 阻止：

```swift
activity = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
    reason: "Sky wallpaper rendering")
```

### 7.5 单块屏睡眠不能停掉全部窗口

原来收到 `screensDidSleep` 就 teardown 所有窗口，合盖后内置屏睡、外接屏还在，但永远等不到唤醒事件 → 全部黑掉。现在改成：睡眠不停窗口，屏幕参数变化时强制重建。

### 7.6 云层接缝

把云切成 56 条横带逐条缩放来模拟透视，条与条之间会露 1px 缝，晴天看不出、阴雨天变白线。现在把透视**烘焙进贴图**（每行反算仰角），整层一次 `drawImage`。

### 7.7 坐标投影

相机方位跟随太阳 65%（`CAM_AZ = 180 + (sunAz-180)*0.65`），太阳才会横向漂移而不是死钉在中间。

---

## 8. 调试方法

### 菜单里现成的

- **预览时刻**：跟随当前时间 / 07:00 日出 / 12:30 正午 / 16:40 日落 / 21:00 夜晚
- **预览天气**：跟随实际 / 晴 / 多云 / 阴 / 小雨 / 大雨 / 暴雨 / 小雪 / 大雪 / 暴雪 / 大风暴雨 / 雾
- **水面刷新率**：跟随屏幕 / 15 / 30 / 60（默认）/ 120

### 直接改 URL 参数（浏览器里调渲染器）

```
sky.html?lat=39.9042&lon=116.4074&at=16.7&cloud=0.9&rain=0.8&wind=12&winddir=270
```

| 参数 | 含义 |
|---|---|
| `at` | 冻结在某个小时（0-24） |
| `d` | 日期 YYYY-MM-DD |
| `cloud` | 云量 0-1 |
| `rain` / `snow` / `fog` | 0-1 |
| `wind` / `winddir` | 风速 m/s / 风向（来向） |

### 当前偏好设置

```bash
defaults read local.sky.wallpaper
```

| 键 | 含义 |
|---|---|
| `city` | 城市名 |
| `waterFps` | 水面帧率上限 |
| `onlyExternal` | 只在外接屏显示 |
| `syncLockScreen` | 是否写系统壁纸 |
| `restoreOnQuit` | 退出是否恢复原壁纸 |
| `previewAt` | 预览时刻（**不为空会冻结时间**） |
| `weatherTest` | 预览天气覆盖参数 |
| `origWallpapers` | 启动时记住的原壁纸路径 |

---

## 9. 已知限制

1. **锁屏只能是静态快照**，最多 10 分钟延迟（系统壁纸不支持动画）。
2. **未签名、未公证**。本机用没问题；拷给别人会被 Gatekeeper 拦（右键打开可绕过）。ad-hoc 签名每次重编会变化，可能导致开机自启项需重新勾选。
3. **双屏各自渲染**，每屏独立 WebView（当前双屏 WebContent 合计仅约 63 MB 内存）。

---

## 10. 更新记录（2026-12-14）

### v0.3
- **默认启用方案 A 地平线前景（远山海湾 + 孤岛旋转灯塔）**，并在偏好设置与菜单栏支持实时无闪黑切换：`远山海湾 · 孤岛灯塔` / `远岸城市 · 跨海大桥` / `极简孤岛 · 海岸孤松` / `纯净海面`
- **海面质感大幅升级**：多向长波涌浪 + 双层反向漂移有机噪声法线 + 柔化海岸倒影（消除生硬暗区割裂，明暗过渡丝滑自然）+ 碎金/银蓝日月反光 + 大风微沫 + 贴海薄雾
- **动态彩蛋（可一键开关）**：远海航船（夜里亮起舱灯与红绿航行灯及水面微光）、日落/白天飞鸟群、晴夜高频柔和流星；银河推迟至太阳落到 -6.5° 以下再自然浮现

### v0.2

- **渲染引擎全面升级为 WebGL + 2D 降水混合管线**：
  - 2048×1024 Perlin-Worley 双层云启动时在 GPU 一次性烘焙（~3ms），彻底消除白天每 24 秒约 180ms 的主线程卡顿，云朵边缘柔化且具备真实太阳方向受光与银边
  - 3D 球面月相（屏幕圆校正 + 真实太阳向量照明 + 深夜微弱地照/灰光），彻底修复残月方向反和暗面黑洞 bug，星星在月盘后自动遮挡，云和雾正确遮挡月亮
  - 真实 J2000 亮星表（约 165 颗真实恒星含猎户座/天狼星/北斗等 + 950 颗赤道背景星）随恒星时旋转，银河按真实银道面朝向与暗尘带绘制
  - 物理菲涅尔海面实时反射天空与云层，新增月光海面反光、太阳反光随太阳色温变化并在阴/雾天正确衰减
  - 3 层景深虚化雪花、无竖列雨丝 + 海面雨滴涟漪、雷暴云内闪电、夜间暗色调雾/阴天、午夜相机平滑过渡（消除 231° 跳变）、IGN 抖动消除色带
- **Swift 后端重构与体验完善**：
  - `previewAt` 与 `weatherTest` 改为仅本次运行生效并收纳进「预览与调试」子菜单
  - 新增原生「偏好设置...」窗口（11 个城市、实时亮度/暗角调节、帧率与电池省电策略、一键保存桌面截图）
  - 改用 `WKWebView.takeSnapshot` 异步写交替文件名锁屏快照，移除退出时主线程信号量死锁
  - 改用 `CGDisplayIsBuiltin` 识别外接屏、`CGDisplayCreateUUIDFromDisplayID` 稳定标识屏幕、屏幕变化 0.5s 防抖与无闪黑热调尺寸
  - 锁屏/休眠/会话切出时暂停渲染循环，电池/低电量模式自动降帧，天气请求支持状态展示、失败提示与指数退避重试，日志改用 `os.Logger`，初始化 git 仓库

---

## 11. 变更时间线

| 时间 | 内容 |
|---|---|
| 12-11 17:30 | M0 spike：验证桌面层窗口可行（层级表、功耗） |
| 12-11 18:00 | 风格探索：4 种视觉方向样张 |
| 12-11 18:30 | 定稿 B 风格（写实摄影感），做出 24h demo |
| 12-11 19:00 | 移植到 macOS App（WKWebView + 桌面层窗口） |
| 12-11 19:20 | 工程化：设置持久化、锁屏快照、退出恢复、天气 |
| 12-11 19:40 | 图标 + 打包 + 迁到 /Applications |
| 12-11 19:50 | 修复 WebKit 遮挡检测导致的冻结 |
| 12-13 | 观察运行两天，快照正常 |

---

## 12. 如果要从零重建

```bash
# 1. 在仓库根目录直接编译
./build.sh

# 2. 安装
cp -R SkyWallpaper.app /Applications/

# 3. 授权（首次运行如提示"无法验证开发者"）
xattr -d com.apple.quarantine /Applications/SkyWallpaper.app

# 4. 启动
open -a /Applications/SkyWallpaper.app
```

依赖：macOS 13+、Command Line Tools（`xcode-select --install`）。无第三方库。
