# MacKTV 剩余工作实施计划

对应《MacKTV AI 开发任务说明书》第 5 节路线图（MVP 1.1 ~ 1.4）。每个阶段结束时编译必须 0 错误 0 警告，并跑一遍自检脚本。

## 技术路线（已按当前 SDK 核实）

| 需求 | 选型 | 依据 |
| --- | --- | --- |
| EQ / 压缩 / 混响 / 回声 | `AVAudioUnitEQ`、`kAudioUnitSubType_DynamicsProcessor`、`AVAudioUnitReverb`、`AVAudioUnitDelay` | 均 `API_AVAILABLE(macos(10.10))`，系统原生，无第三方依赖 |
| 音准修正 | `AVAudioUnitTimePitch` + 自研基频检测 | 同上；不引入未经验证的第三方插件 |
| 设备枚举 | Core Audio HAL（`kAudioHardwarePropertyDevices`） | `AVAudioSession` 在 macOS 上 `API_UNAVAILABLE` |
| 设备选择 | 切换系统默认设备（应用内明确标注，退出时恢复） | AVAudioEngine 的 outputNode 绑定系统默认设备；换设备需重建 AUHAL 图，成本与风险远高于收益，详见下方「边界评估」 |
| 录音导出 | `mainMixerNode` 上挂 tap → `AVAudioFile` 写盘 | 复用现有渲染链，不额外占用设备 |
| 歌词 | 自研 LRC 解析（纯逻辑，可单测） | 格式简单，无需第三方库 |

### AVAudioEngine 与 Core Audio HAL 的边界评估

- `AVAudioEngine` 的 `inputNode` / `outputNode` 固定绑定**系统默认**输入输出设备，没有公开 API 可指定其它设备。
- 要做到「应用内选设备且不影响系统设置」，必须放弃 `AVAudioEngine` 的 IO 节点，改用裸 Audio Unit 自行搭建 AUHAL 输入输出、渲染回调、混音与计量——相当于重写整个音频层，风险与工作量远超本阶段收益。
- 结论：MVP 1.1 采用「切换系统默认设备」路线，UI 上明确写清楚，退出应用时恢复原设备；同时保留 Core Audio 的设备枚举与热插拔监听。

## macOS 26.5 上 AVAudioEngine 的实测约束（踩坑记录）

这三条是用探针逐项试出来的，改动音频图时务必遵守：

1. **麦克风是单声道时，效果链首段必须用立体声格式连接**。
   `engine.connect(inputNode, to: eq, format: inputFormat)`（麦克风原生格式）会让引擎报
   `-10868`；改成用输出设备的立体声格式连接，引擎会在麦克风后自动插入声道转换器。
2. **链上每一段连接都要显式指定格式**。
   这些系统 AU 的默认输出是 44.1 kHz，而硬件通常是 48 kHz；
   用 `format: nil` 让引擎推导会因采样率不一致起不来。
3. **`AVAudioUnitTimePitch` 不能接在麦克风链上**。
   只要麦克风与它同处一条链，引擎初始化输入链时必定触发断言崩溃：
   `required condition is false: false == isInputConnToConverter`。
   该单元在文件/播放器作为信号源时正常。变调改走自研的原生移调器。

---

## 阶段 1：MVP 1.1 音频设备管理 ✅

- [x] `AudioDeviceManager`：枚举全部输入/输出设备（名称、UID、声道数、采样率、传输类型），区分系统默认设备
- [x] 监听设备增删（`kAudioHardwarePropertyDevices`）与默认设备变化
- [x] `AudioEngineManager`：设备变化后安全重启引擎（重建图、重新挂 tap），失败时给出可读错误
- [x] `DeviceSettingsView`：输入/输出设备选择器、设备信息展示、热插拔后自动刷新
- [x] 退出应用时恢复用户原来的系统默认设备
- [x] README 记录 HAL 方案评估结论

## 阶段 2：MVP 1.2 实时人声效果 ✅

- [x] 人声链插入效果器链：`inputNode → EQ → 压缩 → 噪声门 → 混响 → 回声 → 限幅 → voiceMixer`
- [x] 每个效果：启用/旁路开关、参数范围、默认值、单位显示
- [x] 音量保护：效果链末端常开限幅（阈值 -3 dB），避免叠加后削波
- [x] 降噪：用系统 Dynamics Processor 的扩展器参数实现噪声门（如实标注为「噪声门」，不冒充频谱降噪）
- [x] `EffectsView`：分组面板、参数滑块、旁路开关
- [x] 预设：保存 / 载入 / 重命名 / 删除（JSON 存 Application Support）
- [x] 自检 `effects` 模式逐项验证 DSP 行为（EQ +12 dB → 峰值 +3.7 dB；压缩 → RMS 下降；回声 → RMS 上升）

## 阶段 3：MVP 1.3 音准修正 ✅

- [x] 基频检测（归一化自相关，20Hz 在主线程计算，渲染线程只做缓冲写入）
- [x] 调式与调性选择（Major / Minor + 12 个根音）
- [x] 修正量（最大修正音分）、整体旁路
- [x] 移调器：**没有用 `AVAudioUnitTimePitch`**（实测它与麦克风同链会让引擎崩溃），
      改为自研 WSOLA 时间伸缩 + 重采样，实时流式、渲染线程无堆分配
- [x] 数值验证：0 / ±100 / +200 音分，输出频率误差 ≤ 0.17%
- [x] 文档如实说明局限：单音、不改变时值、不做共振峰保持

## 阶段 4：MVP 1.4 K 歌产品功能 ✅

- [x] 歌曲库：本地目录扫描 + 列表 + 搜索
- [x] LRC 歌词解析与同步滚动（当前行高亮）
- [x] 收藏（持久化 + 筛选）
- [x] 人声 / 伴奏比例快捷控制
- [x] 录音导出：WAV / 16 bit / 48 kHz / 立体声，写入混音后的总输出
- [x] 电平表：输入/输出双通道，峰值保持，削波指示
- [ ] 播放列表（未做，界面里也没有入口）

---

## 每阶段通用验收

```bash
Scripts/build-app.sh                                       # 0 错误 0 警告
python3 Scripts/make-test-wav.py
Scripts/run-smoke-test.sh build/test-tone.wav smoke
Scripts/run-smoke-test.sh build/test-tone.wav cycle
Scripts/run-smoke-test.sh build/test-tone.wav replay
```

新增纯逻辑模块（LRC 解析、预设读写、基频检测）补单测级校验，进入 `Tests/` 由自检程序调用。


---

## 验证状态（2026-12-16）

已通过脚本验证：

| 项目 | 结果 |
| --- | --- |
| 编译 0 错误 0 警告 | ✅ |
| smoke：引擎启动 + 麦克风采集 + 伴奏播放 + 电平 | ✅ 麦克风峰值 -34.8 dBFS、输出 -14.5 dBFS、无削波 |
| cycle：10 轮启停循环 | ✅ 0 失败 |
| replay：播完重播进度归零 | ✅ |
| soak：15 分钟连续播放 | ✅ 内存 9.6→9.7 MB（零增长）、CPU 0.0% |
| effects：效果链 DSP 行为 | ✅ 各项参数均产生可测量的信号变化 |
| 变调器频率精度 | ✅ 误差 ≤ 0.17% |
| 基频检测 | ✅ 真实音高误差 ≤ 0.68%，白噪声不误报 |

**待用户实测**（依赖 USB 声卡与系统音频状态，脚本无法替代）：

- 声卡作为默认输入/输出时的端到端听感
- 端到端延迟测量（需要声卡回环）
- 15 分钟人工稳定性与长时间听感
- 变调与录音的实际听感

> 一次开发过程中强杀应用导致 CoreAudio 输出端失效（引擎"启动成功"却不渲染），
> 需要 `sudo launchctl kickstart -k system/com.apple.coreaudiod` 重启音频服务，
> 并重新插拔 USB 声卡。相关防护已落到代码里：播放器启动改为按"引擎是否真的在渲染"判断，
> 设备异常时给出可读错误而不是崩溃。
