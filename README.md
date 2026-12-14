# SkyWallpaper

A lightweight, real-time astronomical & weather-driven live sky wallpaper for macOS (Swift + WKWebView + WebGL).

把一片由**真实天文与实时天气驱动**的动态海天铺在 macOS 桌面壁纸层上（位于系统壁纸之上、桌面图标与小组件之下），无第三方依赖，无需安装 Xcode，仅需 Command Line Tools 即可一键编译运行。

| 日落（Golden Hour） | 暮光（Blue Hour） | 星空夜海（Night） |
|---|---|---|
| ![Sunset](docs/preview-sunset.jpg) | ![Dusk](docs/preview-dusk.jpg) | ![Night](docs/preview-night.jpg) |

---

## 核心特性

- **真实天文演算**
  - 按城市经纬度、时区与当前时刻实时计算太阳、月亮方位与高度角（含大气折射修正）
  - **3D 球面月相**：按真实太阳光照向量实时渲染盈亏、月牙倾角、月海纹理与深夜微弱地照/灰光
  - **真实 J2000 星空与银河**：内置约 165 颗真实亮星（猎户座、天狼星、北斗等）+ 950 颗赤道背景星随恒星时旋转，银河按真实银道面朝向与暗尘带绘制
- **WebGL 程序化天空、体积感云层与有机海面**
  - 启动时在 GPU 一次性烘焙 `2048×1024` 无缝 Perlin-Worley 双层云（卷云 + 积云），零主线程卡顿，支持太阳方向 3D 自阴影、银边与日落暖红云底
  - 物理菲涅尔海面：多向涌浪 + 双层反向漂移有机噪声法线，实时反射天空、云层与岸景，支持随太阳色温变化的碎金反光、晴夜月光银蓝反光与贴海薄雾
  - IGN 抖动消除 8-bit 天空渐变色带
- **实时天气联动（Open-Meteo，免 API Key）**
  - 每 15 分钟自动获取云量、降水、WMO 天气码、能见度、风速与风向，支持失败状态提示与指数退避重试
  - 覆盖晴 / 多云 / 阴 / 毛毛雨 / 雨 / 暴雨 / 雷暴云内闪电 / 三层景深虚化雪花 / 昼夜自适应雾霾，雨丝随真实风向倾斜并附海面雨滴涟漪
- **可切换地平线前景与动态彩蛋**
  - 偏好设置与菜单栏支持实时无闪黑切换：`远山海湾 · 孤岛灯塔`（默认，含双光束菲涅尔缓转灯塔与守塔人小屋）/ `远岸城市 · 跨海大桥` / `极简孤岛 · 海岸孤松` / `纯净海面`
  - 可开关动态彩蛋：从左到右缓缓远去的远海航船（透视缩小、平滑淡入淡出）、飞鸟群与晴夜偶发流星
- **原生 macOS 集成与低能耗设计**
  - 支持内置 Retina + 外接多屏（`CGDisplayIsBuiltin` + `CGDisplayCreateUUIDFromDisplayID`）、屏幕热插拔防抖
  - 锁屏同步（每 10 分钟通过 `WKWebView.takeSnapshot` 异步更新系统壁纸）、退出时自动恢复原壁纸、一键保存当前壁纸截图、开机自启
  - 自适应帧率 + 电池/低电量自动降帧 + 锁屏/休眠/切出自动暂停渲染

---

## 编译与安装

**依赖**：macOS 13.0+（Apple Silicon）、Xcode Command Line Tools（`xcode-select --install`）。无任何第三方库。

```bash
git clone https://github.com/Chase-Beauty/SkyWallpaper.git
cd SkyWallpaper

# 编译并 ad-hoc 签名生成 SkyWallpaper.app
./build.sh

# 安装到「应用程序」并启动
cp -R SkyWallpaper.app /Applications/
open -a /Applications/SkyWallpaper.app
```

首次运行若系统提示未签名开发者，可执行一次：

```bash
xattr -d com.apple.quarantine /Applications/SkyWallpaper.app
```

点击菜单栏右上角的「太阳 + 地平线」图标即可打开 **偏好设置...**（切换城市、地平线前景、亮度/暗角、帧率、彩蛋、锁屏同步等）或进入「预览与调试」体验不同时刻与天气。

---

## 目录结构

```text
.
├── main.swift        # macOS App 主体：多屏桌面层窗口、菜单栏、偏好设置、Open-Meteo 天气、锁屏快照、休眠省电
├── sky.html          # WebGL + Canvas 2D 渲染器本体（天文、云、海面、地平线场景、雨雪雾雷暴、彩蛋）
├── build.sh          # 编译、打包与 ad-hoc 签名脚本
├── Info.plist        # Bundle 配置（LSUIElement、最低系统版本 13.0）
├── icon.html         # Canvas 图标设计稿
├── AppIcon.icns      # 应用图标
├── HANDOVER.md       # 架构说明、技术踩坑记录与更新日志
└── docs/             # 效果预览图
```

---

## 浏览器调试渲染器

`sky.html` 也可以直接在浏览器里通过 URL 参数调试：

```text
sky.html?lat=39.9042&lon=116.4074&at=16.72&scene=bay&cloud=0.36&wind=6
```

常用参数：`at`（小时 0–24）、`d`（日期 `YYYY-MM-DD`）、`scene`（`bay` / `city` / `island` / `none`）、`cloud` / `rain` / `snow` / `fog` / `thunder`（`0–1`）、`wind` / `winddir`、`eggs`（`0` / `1`）。

---

## Contributors

- [@Chase-Beauty](https://github.com/Chase-Beauty) — Creator, product direction & visual tuning
- **Antigravity** (Google DeepMind) — WebGL sky/ocean/lighthouse renderer, astronomy & Swift macOS architecture co-development

