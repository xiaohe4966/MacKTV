# MacKTV 1.0

[![CI](https://github.com/xiaohe4966/MacKTV/actions/workflows/ci.yml/badge.svg)](https://github.com/xiaohe4966/MacKTV/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
![macOS](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)

原生 macOS K 歌 / 实时人声混音应用。播放伴奏的同时采集麦克风人声，把两路混合后输出到系统当前音频输出设备。

MVP 1.0 只做稳定可验证的实时音频链路；EQ、混响、降噪、音准修正在界面里明确标注为「规划中」，没有用假数据冒充。

---

## 1. 已实现功能

| 功能 | 状态 |
| --- | --- |
| 原生 SwiftUI 深色主窗口 | ✅ |
| 麦克风权限状态显示与申请 | ✅ |
| 使用系统默认输入/输出设备启动音频引擎 | ✅ |
| 麦克风实时监听开关 | ✅ |
| 伴奏导入（WAV / MP3 / M4A / AIFF 等 AVFoundation 支持格式） | ✅ |
| 伴奏播放 / 暂停 / 停止 | ✅ |
| 人声音量、伴奏音量、主输出音量独立调节 | ✅ |
| 人声 + 伴奏混合输出 | ✅ |
| 引擎状态、真实输入/输出电平、峰值保持、削波告警 | ✅ |
| 设备枚举与选择（切换系统默认设备，退出时还原） | ✅ |
| EQ / 压缩器 / 噪声门 / 混响 / 回声 / 限幅 | ✅ |
| 效果预设的保存 / 载入 / 重命名 / 删除 | ✅ |
| 音准修正（调性 + 调式 + 修正量，自研移调器） | ✅ |
| 歌曲库（目录扫描 / 搜索 / 收藏） | ✅ |
| LRC 歌词同步（当前行高亮） | ✅ |
| 录音导出（WAV / 16 bit / 48 kHz / 立体声） | ✅ |
| 整机配置的保存 / 载入 / 重命名 / 删除 / 重置 | ✅ |

未实现（界面中标注「规划中」）：频谱降噪、伴奏循环与切片、录音与伴奏分轨导出、应用内音频插件宿主。

### 配置与预设的区别

- **效果预设**：只存效果链参数（EQ、压缩、混响……），在「人声效果」区管理。
- **配置**：存整套使用状态（人声/伴奏/输出音量、监听开关、效果参数、音准修正的调性与修正量、输入输出设备），在「配置」区管理，可一键切回。

---

## 2. 环境

本项目当前**不依赖 Xcode**，用系统自带的 Swift 编译器 + Command Line Tools 即可构建。

实测构建环境：

| 项目 | 值 |
| --- | --- |
| macOS | 26.5.1 (25F80) |
| 架构 | arm64 (Apple Silicon) |
| Swift | 6.3.2（`swift --version`） |
| SDK | MacOSX26.5.sdk（Command Line Tools 自带） |
| Xcode | 未安装（`xcode-select -p` 指向 `/Library/Developer/CommandLineTools`） |

---

## 3. 构建

```bash
cd MacKTV
Scripts/build-app.sh
```

脚本做四件事：

1. `swiftc` 编译 `App/` `Audio/` `Music/` `Views/` 下的 12 个 Swift 文件（`-swift-version 5 -O`，目标 `arm64-apple-macosx14.0`）；
2. 组装 `build/MacKTV.app`（可执行文件 + `Info.plist`）；
3. 用 `codesign --options runtime --sign -` 做 ad-hoc 签名（Hardened Runtime + 麦克风输入 entitlement）；
4. `codesign --verify` 校验签名。

产物：`build/MacKTV.app`。

> 当前机器没有安装 Xcode，所以仓库里**没有** `MacKTV.xcodeproj`。等装好 Xcode 后再补一个已验证可打开的工程文件；在那之前用上面的脚本构建。

---

## 4. 运行

```bash
open build/MacKTV.app
```

> **图标缓存的坑**：macOS 的 LaunchServices 会按路径缓存图标。如果某个路径在图标存在之前
> 就注册过，Finder / 访达 / 程序坞里可能仍显示通用文档图标。换个路径即可解决，
> 例如 `cp -R build/MacKTV.app ~/Applications/MacKTV.app` 后从新路径启动，
> 或注销该路径：`lsregister -u build/MacKTV.app && lsregister -f build/MacKTV.app`。

### 打包与发布

```bash
Scripts/make-icon.sh     # 重新生成 Resources/AppIcon.icns
Scripts/package.sh       # Release 构建 → dist/*.zip + dist/*.dmg + SHA-256
```

产物在 `dist/`：`MacKTV-1.0.0-macOS-arm64.zip`、`.dmg`、`.sha256`。
已发布到 <https://github.com/xiaohe4966/MacKTV/releases/tag/v1.0.0>。

> 应用是 ad-hoc 签名，在别的 Mac 上首次打开会被 Gatekeeper 拦下，
> 右键点「打开」即可放行。

首次运行：

1. 界面顶部显示当前输入/输出设备（系统默认设备）。
2. 「麦克风」区点击**请求麦克风权限**，在系统弹窗中点「允许」；也可以直接点「启动引擎」，系统会在此时弹窗询问。
3. 「伴奏」区点击**选择音频文件** 选一个 WAV。
4. 点「播放」，伴奏与人声会一起从输出设备出来。
5. 打开「实时监听」开关即可在耳机里听到自己的声音。

生成一个测试音频：

```bash
python3 Scripts/make-test-wav.py   # 生成 build/test-tone.wav（10 秒 440Hz 立体声）
```

---

## 5. 权限说明

- **麦克风**：`Resources/Info.plist` 中声明了 `NSMicrophoneUsageDescription`。应用不会在启动时直接抢麦克风，而是先调用 `AVCaptureDevice.requestAccess(for: .audio)`，系统弹窗点「允许」后才启动音频引擎。权限被拒绝时界面显示「已拒绝，请在系统设置中开启」并提供跳转按钮。
  - 注意：判断授权状态一律以 `requestAccess` 的回调为准。`AVCaptureDevice.authorizationStatus()` 会在进程内缓存首次查询结果——如果先查了再授权，之后永远返回旧值 `.notDetermined`（实测踩过）。
- **沙盒**：**已关闭 App Sandbox**（保留 Hardened Runtime）。因此 `NSOpenPanel` 选中的文件在应用运行期间可直接读取，不需要安全作用域书签。若后续要提交 App Store 分发，需要改为开启沙盒 + `com.apple.security.device.audio-input` + `user-selected.read-only`，并在读取文件时使用 security-scoped bookmark。
- **隐私**：所有音频只在本机处理，代码中没有任何网络请求，`NSAppTransportSecurity` 明确关闭了任意加载。
- **签名**：当前是 ad-hoc 签名，仅供本机运行；分发给其他人需要开发者证书签名。注意 ad-hoc 签名每次重新构建都会变化，系统可能要求**重新授权一次麦克风**（弹窗点「允许」即可）。用开发者证书签名后授权按证书与 bundle id 绑定，重建不会失效。

---

## 6. 自动化自检

`Scripts/run-smoke-test.sh` 会编译一个无界面的自检程序，驱动同一套音频代码（`Audio/` + `Music/`），不经过界面。四种模式：

```bash
Scripts/run-smoke-test.sh                                  # smoke：启动→采集→播放→电平判定
Scripts/run-smoke-test.sh build/test-tone.wav cycle         # cycle：10 轮启停循环
Scripts/run-smoke-test.sh build/test-tone.wav replay        # replay：播完后重播，进度必须归零
Scripts/run-smoke-test.sh build/test-tone.wav soak 15       # soak：连跑 15 分钟，采样内存与 CPU
Scripts/run-smoke-test.sh build/test-tone.wav effects       # effects：逐项验证效果链的 DSP 行为
Scripts/run-smoke-test.sh build/test-tone.wav config        # config：验证配置的保存/载入/重置与存储读写
```

自检程序沿用 App 的 `Info.plist`（同一个 bundle id），因此麦克风授权与 App 共用；它不写 UserDefaults，不会改动 App 的设置。

### 实测结果（2026-12-16，macOS 26.5.1 / arm64）

**smoke**

```
[2] 输入格式: 48000 Hz / 1 声道 / 输出格式: 48000 Hz / 2 声道
[5] 播放状态: playing=true position=2.98s
[6] 麦克风电平: 0.330 峰值 -36.0 dBFS（区间最高 -34.8）
[7] 输出电平: 0.689 峰值 -15.4 dBFS（区间最高 -14.5） 削波=false
[8] 结论: 输出有信号=true 麦克风有信号=true
```

**cycle（10 轮「启动引擎 → 播放 → 暂停 → 恢复 → 停止 → 停引擎」）**

```
[轮次 1..10] 播放=true 暂停=true 恢复=true 停止=true 引擎停=true → OK
[总结] 10 轮启停循环完成，失败轮次=0，重新启动=true
```

**replay（播完后再次播放）**

```
[1] 首次播放到结尾: 位置=10.00s 仍在播放=false
[2] 再次播放 2 秒后: 位置=2.01s 仍在播放=true
[3] 结论: 播完状态=OK 重播进度归零=OK
```

**soak（15 分钟连续播放，每 30 秒采样）**

```
[3] 运行结束，伴奏自动重播 90 次
[4] 内存: 起始 9.6 MB → 结束 9.7 MB，增长 0.1 MB
[5] CPU 平均占用 0.0%（用户态 0.17s / 870 秒）
[6] 结论: 内存无持续增长，CPU 正常
```

> 第一轮 soak 采样时发现输出大部分时间是静音——测试文件播完要等下一个采样点才重播，音频只连续了 1/3 时间，对"持续音频下是否漏音/泄漏"验证不够扎实。改成每秒检查重播后，15 分钟内输出稳定在 -30 dBFS 左右，音频不间断。

### 自检过程中发现并修复的缺陷

| 缺陷 | 症状 | 根因 | 修复 |
| --- | --- | --- | --- |
| 选文件即崩溃 | 点「选择音频文件」后应用闪退 | `AVAudioPlayerNode` 没有 `attach` 到引擎，`connect` 抛 NSException | 连接前先 `engine.attach(node)` |
| 停止后状态错乱 | 按「停止」后进度条跳到文件末尾、播放状态显示错误 | `node.stop()` / `reset()` **也会触发**调度缓冲的完成回调，被误当成"播放完毕" | 每次调度分配代号，被取消的回调按代号丢弃 |
| 监听开关无效 | 开关显示为开，但引擎是"未启动"，听不到任何声音 | 设置被持久化，启动时 `onChange` 不触发 | 启动时补一次状态对齐，打开监听自动拉起引擎 |
| 重播进度累加 | 文件播完再播，进度条显示 570s、600s 这种累计时长 | 播放器的时钟基准只有 `reset()` 才归零 | 记录调度时的基准位置，进度按"当前文件内"计算 |
| 权限状态刷不出来 | 系统弹窗点了「允许」，界面仍显示"尚未授权" | `AVCaptureDevice.authorizationStatus()` 在进程内缓存首次查询结果，授权前查过就一直返回旧值 | 以 `requestAccess` 的回调为准；引擎启动前先过权限闸门 |

> 最后一条是实测踩到的坑，不是推测：授权后 `authorizationStatus()` 仍返回 `.notDetermined`，而 `requestAccess` 的回调返回 `granted = true`。

---

## 7. 实机验收步骤（USB 声卡 + 有线耳机）

对应说明书第 9 节。逐条执行并记录结果：

> 本机已接入 USB 声卡 **C-Media USB Headphone Set**（USB 传输，1 输入 / 2 输出，48 kHz），实测应用已能正确把它识别为输出设备。**但系统默认输入仍是「MacBook Air 麦克风」**，需要手动把输入也切到声卡，麦克风才会走声卡。

1. USB 声卡插入 Mac，「系统设置 → 声音」里把**输入**和**输出**都切到声卡（当前输出已是声卡，输入还是内置麦）。
2. 启动 `build/MacKTV.app`，顶部应显示声卡名称而不是「MacBook Air 麦克风/扬声器」。
3. 首次运行点「请求麦克风权限」→ 系统弹窗允许。
4. 点「启动引擎」，右上角状态应变为「正在运行」，下方显示输入/输出采样率与声道数。
5. 戴上**有线耳机**，打开「实时监听」，对着麦克风说话——耳机里应能听到自己的声音，麦克风电平条随之跳动。
6. 导入 WAV，点「播放」——耳机里应同时听到伴奏和自己的声音，两个音量滑块分别独立生效。
7. 点「暂停」「停止」再「播放」，引擎不应崩溃、无爆音。
8. 拔掉声卡 / 切换系统默认设备，界面上的设备名应自动更新（应用内仍显示系统默认设备，未做应用内选择）。
9. 断开声卡后点「启动引擎」，界面应显示可理解的错误：「系统当前没有可用的音频输入设备…」。
10. 连续运行 15 分钟以上，观察是否有爆音、卡死或内存持续增长（`活动监视器`看内存）。
11. 监听时务必用有线耳机。用扬声器播放时，麦克风会拾取扬声器声音形成啸叫，这是物理链路问题，不是软件缺陷。

### 关于延迟

当前版本**没有**做端到端延迟实测，也没有对外宣称「低延迟」。已知的量化事实：引擎以硬件采样率运行（实测 48000 Hz），电平监测 tap 使用 1024 帧缓冲。真实的输入→输出延迟取决于声卡缓冲设置，需要用声卡回环或外部测量手段测定后再记录。

---

## 8. 已知限制

- 关闭监听时麦克风仍在采集（仅把该路增益降到 0），系统隐私指示灯依旧亮起。
- 伴奏只支持顺序播放，没有循环、进度拖动、切片。
- **设备选择实际是切换系统默认设备**：macOS 上 `AVAudioSession` 不可用，`AVAudioEngine` 的 IO 节点绑定系统默认设备，做不到「应用内独占某设备且不影响系统设置」。应用退出时会自动还原你原本的选择。
- **降噪是噪声门（向下扩展器）**，只压低低于门限的底噪，不是频谱降噪；系统没有可用的频谱降噪 AU。
- **压缩器没有独立的压缩比输入**：用的是 Apple 动态处理器，压缩强度由「阈值 + 余量」决定，比值由系统自动推导。
- **音准修正是基于移调的自研实现**（WSOLA + 重采样）：只修正单音，不改变时值，不做共振峰保持；原始音高检测在噪声段会失效（此时不修正）。
- 变调链会把人声多绕一段环形缓冲，监听时比未变调时多一点延迟。
- 录音是混合后的总输出，不能分轨导出。

---

## 9. 目录结构

```
MacKTV/
├── App/          MacKTVApp.swift, AppModel.swift, AppSettings.swift,
│                 AppConfiguration.swift
├── Audio/        AudioEngineManager.swift, AudioMixer.swift,
│                 AudioLevelMonitor.swift, AudioDeviceManager.swift
├── Music/        MusicPlayer.swift, Song.swift
├── Views/        ContentView.swift, PlayerView.swift, MixerView.swift,
│                 EffectsView.swift, LibraryView.swift, LyricsView.swift,
│                 DeviceSettingsView.swift, ConfigurationView.swift
├── Effects/      VoiceEffects.swift, PitchShifter.swift, PitchCorrector.swift,
│                 VoicePitchProcessor.swift, EffectPresetStore.swift
├── Tests/        EngineSmokeTest.swift
├── Resources/    Info.plist, MacKTV.entitlements
├── Scripts/      build-app.sh, run-smoke-test.sh, make-test-wav.py
├── .github/      workflows/ci.yml
├── build/        构建产物（MacKTV.app / MacKTV-SmokeTest.app / test-tone.wav）
├── LICENSE
└── README.md
```

### 音频图

```
inputNode  ──▶ voiceMixer ──┐
                           ├──▶ mainMixerNode ──▶ outputNode
playerNode ─▶ backingMixer ┘
```

- 监听开关 = `voiceMixer.outputVolume` 在 0 与人声音量之间切换，不断连节点，避免爆音。
- 电平在渲染线程上逐帧计算 RMS 与峰值，只做算术、无堆分配、无 UI 更新；界面以 20Hz 读取快照刷新。
- 削波判定：输出峰值 ≥ 0.999 报警，降到 0.97 以下才解除。

---

## 10. 开源与贡献

仓库：<https://github.com/xiaohe4966/MacKTV>

### 许可

MIT（见 [LICENSE](LICENSE)）。本项目全部音频处理都在本机完成，不上传任何用户音频。

### 贡献流程

1. Fork 后从 `main` 切分支。
2. 改动后本地跑一遍：

   ```bash
   Scripts/build-app.sh                 # 编译必须 0 错误 0 警告
   python3 Scripts/make-test-wav.py
   Scripts/run-smoke-test.sh build/test-tone.wav smoke
   Scripts/run-smoke-test.sh build/test-tone.wav cycle
   Scripts/run-smoke-test.sh build/test-tone.wav replay
   Scripts/run-smoke-test.sh build/test-tone.wav soak 15   # 可选，耗时 15 分钟
   ```

3. 提 PR，CI 会在 macOS 14 / 15 上自动编译并校验产物。

> CI 只做编译与产物校验，不跑音频链路——GitHub 的 runner 没有音频输入设备，跑真实音频测试会误报。

### 关于 Xcode 工程

仓库不含 `MacKTV.xcodeproj`：项目最初在**没有安装 Xcode** 的机器上开发，用 `Scripts/build-app.sh`（`swiftc` + 手工组装 `.app` + ad-hoc 签名）构建。装好 Xcode 后可以直接 `open` 构建产物调试，或按上面的脚本继续开发。

