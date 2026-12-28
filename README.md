# TTS 测试 APK（系统 TTS 探针）

给 digest_reader 选朗读方案用的**独立测试包**（包名 `com.biteric.tts_probe`，不会覆盖 digest_reader，也不改它）。
用手机自带的 Android 系统 TTS（Flutter `flutter_tts`）朗读真实日报片段，并把各机的引擎/音色/参数情况显示出来，供三台手机（鸿蒙 4.x 华为定制、三星、纯血鸿蒙安卓兼容模式）分别验证。

## 下载

- **arm64-v8a（推荐，三台手机都选它）**：release 资产 `tts-probe-1.0.0-test1-arm64-v8a.apk`（约 16 MB）
- universal（含 x86，备选/模拟器用）：`tts-probe-1.0.0-test1-universal.apk`（约 46 MB）

安装：允许浏览器/文件管理器“安装未知应用”后点 APK 即可。需 Android 7.0+（minSdk 24）。

## 怎么用（每台手机都做一遍）

1. 打开 App，看 **① 诊断** 卡：机型、Android 版本、TTS 引擎列表、包管理器可见的 TTS 服务、默认引擎、音色数、`maxInputLength`。点 **复制诊断** 把内容发回。
2. 若引擎列表为空：点 **系统 TTS 设置**，看系统里是否可得引擎（三星常自带 Samsung TTS / Google 语音服务；华为机可能需要装讯飞语音引擎、MultiTTS 等）。
3. 选 **引擎**（若多个）和 **音色**（右下“选择音色”可搜索；默认只看中文，可取消勾选看全部）。
4. 选 **测试内容** 里的 5 段真实日报片段之一（或“自定义文本”粘贴任意文字）。
5. 调参数并试听：
   - **语速** 0.5 = 正常 1.0×（范围 0.25–1.5，即 0.5×–3× Android 原生速度）
   - **音高** 0.5–2.0，**音量** 0–1
   - **分块**：整段 / 按段≈320字 / 按句（切块数量会实时显示）
6. 点 **朗读**，观察：开播延迟、中英混排（nami / Nix / Flathub / python3@3.12 等）读得对不对、数字（11.2 个月）读法、句间停顿、进度条是否前进（依赖引擎回报进度事件）、**暂停/继续** 是否从断点接上、**停止** 是否立即停。
7. 事件日志（最近 8 条）会显示 `onStart/onComplete/onPause/onError` 与 setVoice/setLanguage 返回值。

## 设计说明与已知边界

- 诊断区同时用 **TextToSpeech.getEngines()** 和 **PackageManager.queryIntentServices(TTS_SERVICE)** 两条路查引擎——Android 11+ 需在 Manifest `<queries>` 声明 `android.intent.action.TTS_SERVICE`，已加。两条都空 = 该环境确实没有系统 TTS 服务（典型：纯血鸿蒙安卓兼容层）。
- 无引擎时点“朗读”会直接提示，不会干等。
- **暂停/继续**用 Dart 侧记块号+已读字符偏移实现（`stop()` 后从当前块偏移重播），因此引擎必须回报逐字进度（Android 8+ 的 `onRangeStart`）才能精确续播；不回报进度的引擎会从当前块开头重播。日志里“进度事件”计数可判断。
- 分块播放是逐块 `QUEUE_FLUSH` + `awaitSpeakCompletion`；整段模式下若超过 `maxInputLength`（本机显示 4000）会自动合并/拆块。
- 这个包只测**系统 TTS**（免费、零流量、离线路线）。若三台手机里纯血鸿蒙兼容层没有可用的 TTS 服务，则系统 TTS 路线对那台机判死，digest_reader 的朗读应走“按需云 TTS + 本地缓存”主线。

## 样例内容

来自 2026-12-26 的 HN 中文日报（`C:/2/hn-digest/days/2026-12-26.json`）：

1. 本期速览 overview（283 字，多行·要点）
2. 短条：标题+一句话要点（50 字）
3. 中英混排全文：nami / Nix（1623 字）
4. 中文为主全文：奥威尔谈甘地（1378 字）
5. 数字+术语密集：Epoch AI（1655 字）

## 构建

```bash
export ANDROID_HOME=D:/android-sdk JAVA_HOME=D:/jdk17
export HTTPS_PROXY=http://127.0.0.1:2090 HTTP_PROXY=http://127.0.0.1:2090
D:/flutter/bin/flutter build apk --release --split-per-abi
D:/flutter/bin/flutter test   # 6 条切块单测
```

Flutter 3.41.9 / flutter_tts 4.2.5 / release 用 debug keystore 签名（方便覆盖升级测试包）。
