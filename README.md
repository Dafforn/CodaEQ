# CodaEQ — Coda 均衡器插件 v0.1.2（实验版）

给 Coda（0.1.7，`wow.caicai.coda`）加一个用户均衡器：10 段 EQ + 音效预设 +
混响/延迟场景 + 左右平衡。单个 `CodaEQ.dylib`，导入 LiveContainer 的
Coda 专属模块文件夹，由 TweakLoader 加载，和 CodaTweak / 歌词增强同类。

## 当前状态（2026-12-14）

v0.1.2 已在真机（LiveContainer + Coda 0.1.7）跑通：手动签名后可加载，
悬浮 EQ 按钮与面板正常，预设/推子/混响开关可用，实际听感效果确认可以。
AutoMix 过渡、设置持久化等长时使用项还在继续观察，欢迎反馈。

## 为什么不是官方 `.codaplugin`

Coda 官方插件是 JavaScript 音源插件（`plugin.json` + `activate(coda)`），
只交搜索/播放/歌词等数据，宿主不提供音频 DSP 接口，也没有插件设置界面
（PluginSDK 说明里写明「插件设置界面尚未提供」）。均衡器必须进到播放的
音频图里，所以只能走 dylib 注入这条路。

## 原理

Coda 每首歌新建一个 `AudioPlayer` / `AVAudioEngine`，链路是：

```
inputNode -> TimePitch(倍速) -> AutoMix 三段 EQ -> mainMixerNode -> 输出
```

本插件 swizzle `-[AVAudioEngine connect:to:format:]`，在
「AutoMix EQ -> mainMixer」这一步把自己的链插进去：

```
AutoMix EQ -> 10 段 EQ -> 混响 -> 延迟 -> mainMixerNode
```

- AutoMix 自己的三段 EQ 不动，过渡动画照常。
- AutoMix 的两个 deck 各有一条链，共用同一份设置，切歌/过渡都生效。
- 开关、预设、推子只改节点参数，不重连音频图，避免爆音和崩溃。
- 只在 Coda 进程里启用（校验 bundle id / bundle 路径），放错文件夹
  也不会影响别的 App。

## 功能

- 悬浮「EQ」按钮：可拖动，位置会记住；点开面板。面板里可隐藏按钮
  （本次运行），杀掉 Coda 重开恢复。
- 12 个音效预设：平直、低音增强、人声、高音清亮、摇滚、流行、爵士、
  古典、电子、播客、夜晚响度、温暖。手动拉推子自动变「自定义」。
- 10 段手动 EQ：32 / 64 / 125 / 250 / 500 / 1k / 2k / 4k / 8k / 16k Hz，
  每段 ±12 dB，0.5 dB 步进，实时生效。
- 前级增益 -12..+6 dB；「防爆音」默认开，自动把前级压到不削波。
- 8 个音效场景：原声、小房间、音乐厅、教堂、板式、轻回声、空间感、梦幻
  （混响 + 延迟组合）。
- 混响可细调：8 种类型（小/中/大房间、中大厅、大厅、板式、教堂、大厅 II）
  + 混响量。
- 延迟可细调：时间 50..1000 ms、反馈、回声量。
- 左右平衡。
- 设置存 `NSUserDefaults`（`CodaEQ.*`），重启 Coda 保留。
- 首次安装默认平直 + 原声，不改变音色，选了预设才有变化。

## 安装（LiveContainer）

1. 把 `CodaEQ.dylib` 导入 LiveContainer 里 Coda 专属的模块文件夹
   （就是你放 CodaTweak 的那个文件夹；不要放全局文件夹）。
2. 如果你用的是已注入插件的整包 Coda（coda-plugins 收纳版），同样放
   专属文件夹即可，它和收纳/底栏/歌词插件不冲突，入口是悬浮按钮，
   不占设置页。
3. 去 LiveContainer「模块」页点一次签名（Sign）。自动签名偶尔会跳过
   新导入的文件，报 `missing code signature` 就是没签上，手动签一次即可。
4. 彻底退出 Coda 再重开（划掉后台重进）。进 Coda 后几秒内右下区域
   出现圆形「EQ」按钮即加载成功。
5. 播一首歌，点 EQ，选「低音增强」或拉 64 Hz 推子，应该立刻听出变化。

## 测试清单

1. EQ 按钮有没有出现，拖动后位置有没有记住。
2. 播歌时选预设/拉推子，声音有没有实时变化，有没有爆音、卡顿。
3. 切歌、AutoMix 过渡时 EQ 还在不在。
4. 混响场景（音乐厅/教堂）和轻回声有没有效果。
5. 杀掉 Coda 重开，设置还在不在。
6. 有没有闪退；如果有，是打开就退还是播歌/点面板时退。

## 出问题怎么办

LiveContainer 里把 `CodaEQ.dylib` 从 Coda 的模块文件夹移走，彻底重开
Coda，即恢复原样。插件不改 Coda 的数据和配置。

## 构建

- macOS + Xcode：`make`（产物 `build/CodaEQ.dylib`）。
- 无 Apple SDK 的 Linux 交叉编译：`./build-linux.sh`
  （用 `CodaEQStub.h` 最小声明 + 空 .tbd 桩，符号动态解析）。
  v0.1.2 交付的 dylib 就是这样编的，arm64、iOS 16.2+、97 KB，
  已在真机验证可加载、有效果。注意 stub 声明必须和真实 SDK 一致：
  宏（如 `dispatch_get_main_queue`）和非标准 getter（如 `UISwitch.isOn`）
  写错都会在真机上以 dlopen 失败 / unrecognized selector 暴露。
- 仓库自带 GitHub Actions（macos-15），推上去即可用正式 SDK 编一遍对照。

## 版本记录

- v0.1.2（2026-12-14）：修点开关闪退。`UISwitch` 状态的真实 getter
  是 `isOn` 不是 `on`，stub 声明写错导致
  `-[UISwitch on]: unrecognized selector`。已修正，并核对同类属性
  （hidden/enabled/continuous/userInteractionEnabled 的 getter）。
  v0.1.1 已确认：手动签名后可加载，悬浮按钮与面板正常打开。
- v0.1.1（2026-12-14）：修 v0.1.0 在 LiveContainer 加载失败
  （`symbol not found in flat namespace '_dispatch_get_main_queue'`）。
  原因是交叉编译用的声明把 `dispatch_get_main_queue()` 写成了函数，
  实际它在 libdispatch 里是宏，展开为 `&_dispatch_main_q`，不存在
  同名符号。已按真实声明修正，并逐个核对了全部未定义符号。
- v0.1.0（2026-12-14）：首版，真机 dlopen 失败，未能加载。

## 后续想法（v0.2+，等实测反馈再排）

- 入口并入插件收纳页（和 Shelf 协商一个列表项），悬浮按钮可关。
- 按输出设备（耳机/扬声器/车机）自动切换预设。
- 响度均衡/动态压缩（`AVAudioUnitDynamicsProcessor` 或自研限幅）。
- 频响曲线图 + 拖动调点，替代一排推子。
- 预设导入/导出 JSON，分享自己的调音。
- 失真/音色类效果（`AVAudioUnitDistortion`），默认关。
