<p align="center">
  <img src="Resources/AppIcon.png" alt="ProximityLock Logo" width="112" />
</p>

# ProximityLock

`ProximityLock` 是一款纯 macOS 原生菜单栏应用，通过低功耗蓝牙（BLE）广播信号强度（RSSI）估算你与 iPhone 之间的距离，在离开工位时自动锁屏，坐回电脑桌前时自动解锁。

无需在 iPhone 上安装任何伴随应用。只要 Mac 与 iPhone 登录同一 Apple ID 并开启蓝牙，macOS 会自动将 iPhone 轮换的随机蓝牙地址解析为固定 UUID，持续提供实时 RSSI。

## 功能特性

- **离开自动锁屏**：当滤波后的估算距离持续超过锁屏阈值（默认 `4.0 m`，可调 `1.5 m` 到 `10.0 m`），或连续超时收不到蓝牙广播（默认 `15 s`）时，调用 `SACLockScreenImmediate` 锁屏。
- **坐回桌前自动解锁**：仅在经历过离开并锁屏后，检测到手机回到近场阈值内（默认 `1.0 m`，可调 `0.3 m` 到 `3.0 m`）且持续停留（默认 `1.0 s`，可调 `0.5 s` 到 `10.0 s`）时，通过近包事件驱动即时唤醒屏幕并从系统钥匙串读取登录密码完成解锁；解锁中途若检测到已手动解锁，立即中止按键注入以防误输入。
- **解锁基准校准**：将手机放在平时坐电脑前的常用位置（桌前或裤兜），点击校准静置 6 秒即可标定当前工位的桌前解锁基准，自动适配不同桌板材质、手机壳与摆放衰减。
- **抗抖动与防误锁**：
  - 采用 0.5 秒时间分桶去重、5 秒滑动窗口中位值滤波与趋势感知自适应平滑（EMA），既压平静止微抖，又不拖慢真实走动响应。
  - 键鼠活跃（默认 3 秒内有输入）或检测到视频播放、视频会议断言（自动忽略通用 Electron 常驻占位断言）时抑制自动锁屏。
  - 手动锁屏且人仍在桌前时保持锁定，不会原地误解锁；离开再坐回后才恢复自动解锁。
  - 解锁失败自动进入 15 秒或 60 秒冷却，需离开重入或手动解锁后重置，防止死循环输错密码。
- **本地钥匙串加密存储**：macOS 登录密码仅写入本地系统钥匙串（`com.proximitylock.mac`），不落明文文件，不写入日志，且保存后会立即回读校验权限。

## 运行环境要求

- macOS 13 及以上（Apple Silicon 或 Intel）
- 已安装 Xcode 或 Apple Command Line Tools（Swift 5.8 及以上）
- Mac 与 iPhone 均开启蓝牙（建议登录同一 Apple ID 以保持稳定设备 UUID 与设备名）

## 快速开始

### 1. 运行核心单元测试

测试套件覆盖真实移动轨迹回放、单包毛刺抑制、同毫秒突发包防绕过、异步锁屏过渡态、陈旧信号防解锁、手动锁屏防原地解锁、键鼠与防息屏保护、解锁失败冷却与配置约束。

```bash
./Scripts/run_tests.sh
```

如果本机仅安装了 Command Line Tools（未安装完整 Xcode），脚本会自动使用 `swiftc -warnings-as-errors` 编译并运行 `Tests/ProximityCoreTests/ProximityCoreTests.swift`。

### 2. 构建并打包应用

```bash
./Scripts/build_app.sh
```

脚本会编译 release 可执行文件，组装标准菜单栏应用包并优先使用本机已安装的 `Apple Development` / `Developer ID Application` 证书签名（保持辅助功能权限与钥匙串授权在重新编译后不失效；若无证书则自动回退 ad-hoc 签名），产物位于 `build/ProximityLock.app`。

### 3. 启动与首次配置

```bash
open build/ProximityLock.app
```

点击顶部菜单栏图标可直接弹出液态玻璃控制面板（右键图标可快速暂停、校准或退出）。首次启动时，面板顶部会展示 **3 步实时权限与设备清单**，每完成一项自动变绿打勾：

1. **开启蓝牙权限**：自动检测系统蓝牙状态，未授权时一键直达系统蓝牙隐私设置。
2. **绑定你的 iPhone**：在清单内直接展开附近扫描到的 Apple 设备，一键点选绑定。
3. **开通自动解锁（可选）**：一键前往开启 **辅助功能权限** 并保存本机钥匙串登录密码；若只需离开自动锁屏，点击 **仅锁屏** 即可跳过。

完成绑定后，直接在单页主面板即可实时查看估算距离轨道、拖动液态滑块调节坐下解锁与离开锁屏距离、执行 6 秒解锁基准校准；高级定时参数默认折叠收纳，点击 **打开日志文件** 可直接打开 `~/Library/Logs/ProximityLock/proximitylock.log`。

## 距离估算与状态机说明

### 距离换算模型

应用使用 BLE 对数路径损耗模型将滤波后的 RSSI 换算为估算距离：

$$d = 10^{\frac{\text{TxPower} - \text{RSSI}}{10 \cdot n}}$$

默认参数为 `TxPower = -59.0 dBm`、`n = 2.8`，可通过坐姿校准动态更新 `TxPower`。配置层强制保持 `unlockDistanceMeters <= lockDistanceMeters - 0.5`，确保锁屏与解锁之间存在滞回缓冲带。

### 核心状态流转

```text
unpaired / paused
      │
      ▼
  armedNear ──(手动锁屏)──▶ lockedStay ──(远离确认/丢包超时)──┐
      │                                                       ▼
      └────(远离确认/丢包超时且无键鼠活跃)──▶ locking ──▶ lockedAway
                                               │              │
                                         (3s未锁回退)   (近场驻留+信号新鲜)
                                               │              ▼
                                               └── armedNear ◀─ unlocking
                                                                   │
                                                              (3.5s超时失败)
                                                                   ▼
                                                            unlockCooldown
```

## 项目结构

```text
.
├── Package.swift
├── Resources/
│   ├── AppIcon.icns                         # macOS 原生应用图标集（卡通守护小柴犬）
│   └── AppIcon.png                          # 1024x1024 卡通小柴犬 Logo 原图
├── Scripts/
│   ├── build_app.sh                         # 构建 release 二进制并打包签名 ProximityLock.app
│   └── run_tests.sh                         # 运行行为单测（兼容 Xcode 与 CommandLineTools-only）
├── Sources/
│   ├── ProximityCore/                       # 纯 Swift 领域核心（零 UI/系统框架依赖）
│   │   ├── DomainTypes.swift                # RSSI、Meters、DistanceModel、ProximityConfig、状态枚举
│   │   ├── SignalFilter.swift               # 0.5s 时间分桶去重 + 5s 中位值 + 趋势感知自适应平滑与快速近场评估
│   │   └── ProximityStateMachine.swift      # 确定性状态机
│   └── ProximityLock/                       # macOS 系统适配与菜单栏应用
│       ├── main.swift                       # 菜单栏应用入口（LSUIElement）
│       ├── BLEScanner.swift                 # CoreBluetooth 扫描与设备发现
│       ├── SystemController.swift           # 锁屏、唤醒、CGEvent 输入、空闲与电源断言检测
│       ├── KeychainStore.swift              # macOS 钥匙串存取
│       ├── ConfigStore.swift                # UserDefaults 配置持久化
│       ├── ActivityLogger.swift             # 独立本地日志写入（~/Library/Logs/ProximityLock/proximitylock.log）
│       ├── CalibrationSession.swift         # 6 秒解锁基准校准采样器
│       ├── AppCoordinator.swift             # 状态协调与 0.5s 心跳驱动
│       ├── StatusBarController.swift        # 菜单栏左键弹出控制面板、右键快捷菜单与动态状态切换
│       ├── MenuBarShibaIcon.swift           # 顶部菜单栏三姿势小柴犬矢量模板图标（微笑解锁 / 墨镜守护 / 闭眼打盹）
│       ├── LiquidGlassDesignSystem.swift    # 液态玻璃通透背景、无锯齿液态滑块与距离轨道组件
│       ├── OnboardingView.swift             # 首次使用内联 3 步权限与设备准备清单
│       └── SettingsWindowController.swift   # 控制中心风格单页液态玻璃浮窗（NSPopover）
└── Tests/
    └── ProximityCoreTests/
        └── ProximityCoreTests.swift         # 行为单元测试套件
```

## 安全与使用限制

- **仅适用于锁屏解锁，不适用于冷启动**：FileVault 刚开机尚未登录用户会话时，应用尚未运行，需手动输入密码登录。
- **电源休眠限制**：笔记本拔电后进入深度休眠时，CPU 会挂起并暂停蓝牙扫描，此时需手动唤醒电脑；插电不休眠模式下可全自动响应。
- **私有接口与权限说明**：锁屏调用 `login.framework` 的 `SACLockScreenImmediate`，自动解锁依赖 macOS 辅助功能权限通过 `CGEvent` 向锁屏框输入密码。该项目仅供本地自用与学习，不适合上架 Mac App Store。
- **本地钥匙串安全**：如果你希望零密码存储，可在设置中关闭 **坐回桌前自动解锁**，只保留离开自动锁屏功能。
