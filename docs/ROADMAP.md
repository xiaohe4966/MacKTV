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

## 阶段 1：MVP 1.1 音频设备管理

- [ ] `AudioDeviceManager`：枚举全部输入/输出设备（名称、UID、声道数、采样率、传输类型），区分系统默认设备
- [ ] 监听设备增删（`kAudioHardwarePropertyDevices`）与默认设备变化
- [ ] `AudioEngineManager`：设备变化后安全重启引擎（重建图、重新挂 tap），失败时给出可读错误
- [ ] `DeviceSettingsView`：输入/输出设备选择器、设备信息展示、热插拔后自动刷新
- [ ] 退出应用时恢复用户原来的系统默认设备
- [ ] README 记录 HAL 方案评估结论

## 阶段 2：MVP 1.2 实时人声效果

- [ ] 人声链插入效果器链：`inputNode → EQ → 压缩 → 混响 → 回声 → 变调 → voiceMixer`
- [ ] 每个效果：启用/旁路开关、参数范围、默认值、单位显示
- [ ] 音量保护：效果链末端做限幅，避免叠加后削波
- [ ] 降噪：用系统 Dynamics Processor 的扩展器参数实现噪声门（如实标注为「噪声门」，不冒充频谱降噪）
- [ ] `EffectsView`：分组面板、参数滑块、旁路开关、预设位
- [ ] 预设：保存 / 加载 / 重命名 / 删除（JSON 存 Application Support）

## 阶段 3：MVP 1.3 音准修正

- [ ] 基频检测（自相关/YIN，20Hz 在主线程计算，渲染线程只做缓冲写入）
- [ ] 调式与调性选择（Major / Minor + 12 个根音）
- [ ] 修正量（Correction Amount）、速度（Speed）、整体旁路
- [ ] 用 `AVAudioUnitTimePitch` 输出修正后的音高
- [ ] 文档如实说明局限：单音、基于移调（影响时值与共振峰）、不做 formant 保持

## 阶段 4：MVP 1.4 K 歌产品功能

- [ ] 歌曲库：本地目录扫描 + 列表 + 搜索
- [ ] 播放列表
- [ ] LRC 歌词解析与同步滚动（当前行高亮）
- [ ] 收藏（持久化 + 筛选）
- [ ] 人声 / 伴奏比例快捷控制
- [ ] 录音导出：格式 / 采样率 / 位深 / 保存位置明确，写入混音后的总输出
- [ ] 电平表：输入/输出双通道，峰值保持，削波指示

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
