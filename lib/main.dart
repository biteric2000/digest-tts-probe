import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'chunking.dart';

void main() {
  runApp(const TtsProbeApp());
}

class Sample {
  final String label;
  final String text;
  const Sample(this.label, this.text);
}

class TtsProbeApp extends StatelessWidget {
  const TtsProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF2F6FED));
    return MaterialApp(
      title: 'TTS 测试',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorScheme: scheme),
      home: const ProbePage(),
    );
  }
}

class ProbePage extends StatefulWidget {
  const ProbePage({super.key});

  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<ProbePage> {
  static const MethodChannel _native = MethodChannel('tts_probe/native');

  final FlutterTts _tts = FlutterTts();

  // 设备 / 引擎诊断
  String _deviceLine = '读取中…';
  List<String> _engines = [];
  List<String> _ttsServices = [];
  String? _defaultEngine;
  String? _selectedEngine;
  int _maxInputLen = 0;
  List<String> _languages = [];

  // 音色
  List<Map<String, String>> _voices = [];
  Map<String, String>? _selectedVoice;
  bool _zhOnly = true;
  String? _defaultVoiceLine;

  // 参数
  double _rate = 0.5; // flutter_tts: 0.5 = 1x (Android 1.0)
  double _pitch = 1.0;
  double _volume = 1.0;
  String _chunkMode = 'para'; // whole | para | sentence
  String _language = 'zh-CN';

  // 内容
  List<Sample> _samples = [];
  int _sampleIdx = 0;
  bool _useCustom = false;
  final TextEditingController _customCtrl = TextEditingController();

  // 播放状态
  String _status = '正在初始化…';
  bool _speaking = false;
  bool _paused = false;
  int _session = 0;
  List<String> _chunks = [];
  List<int> _chunkStarts = [];
  int _curChunk = -1;
  int _completedChars = 0;
  int _totalChars = 0;
  int _progressEvents = 0;
  int _lastProgressChar = -1;
  int _pauseChunk = 0;
  int _pauseOffset = 0;
  Completer<int>? _chunkDone;
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  final List<String> _log = [];

  @override
  void initState() {
    super.initState();
    _loadSamples();
    _bindHandlers();
    _initTts();
  }

  @override
  void dispose() {
    _session++;
    _tts.stop();
    _customCtrl.dispose();
    super.dispose();
  }

  void _logLine(String s) {
    final ts = DateTime.now().toString().substring(11, 19);
    _log.add('[$ts] $s');
    if (_log.length > 300) _log.removeRange(0, _log.length - 300);
  }

  Future<void> _loadSamples() async {
    try {
      final raw = await rootBundle.loadString('assets/samples.json');
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _samples = list.map((e) => Sample(e['label'] as String, e['text'] as String)).toList();
        _sampleIdx = 0;
      });
    } catch (e) {
      _logLine('加载样例失败: $e');
      if (!mounted) return;
      setState(() {
        _samples = [const Sample('示例', '这是一个文本转语音测试。Hello, this is a test.')];
      });
    }
  }

  Future<T?> _safe<T>(Future<dynamic> Function() f, String label,
      {Duration timeout = const Duration(seconds: 8)}) async {
    try {
      return await f().timeout(timeout);
    } catch (e) {
      _logLine('$label 失败: $e');
      if (mounted) setState(() {});
      return null;
    }
  }

  void _bindHandlers() {
    _tts.setStartHandler(() {
      _logLine('onStart');
    });
    _tts.setCompletionHandler(() {
      _logLine('onComplete');
      _finishChunk(1);
    });
    _tts.setCancelHandler(() {
      _logLine('onCancel');
      _finishChunk(0);
    });
    _tts.setPauseHandler(() {
      _logLine('onPause');
      _finishChunk(0);
    });
    _tts.setErrorHandler((msg) {
      _logLine('onError: $msg');
      _finishChunk(-1);
    });
    _tts.setProgressHandler((text, start, end, word) {
      _progressEvents++;
      _lastProgressChar = start;
      if (!_speaking || _paused) return;
      final now = DateTime.now();
      if (now.difference(_lastUiUpdate).inMilliseconds < 120) return;
      _lastUiUpdate = now;
      if (!mounted) return;
      setState(() {
        _completedChars = (_curChunk >= 0 && _curChunk < _chunkStarts.length)
            ? _chunkStarts[_curChunk] + start
            : _completedChars;
      });
    });
  }

  void _finishChunk(int result) {
    final c = _chunkDone;
    if (c != null && !c.isCompleted) c.complete(result);
  }

  Future<void> _initTts() async {
    // 设备信息（即使 TTS 初始化失败也能拿到）
    try {
      final m = await _native.invokeMethod<Map>('deviceInfo');
      if (m != null) {
        _deviceLine =
            '${m['manufacturer']} ${m['brand']} ${m['model']} · Android ${m['release']} (SDK ${m['sdkInt']}) · ${m['abis']}';
      }
    } catch (e) {
      _deviceLine = '读取失败: $e';
    }
    final svc = await _safe<List>(() => _native.invokeMethod<List>('queryTtsServices'), 'queryTtsServices');
    _ttsServices = (svc ?? []).map((e) => e.toString()).toList();

    await _safe<dynamic>(() => _tts.awaitSpeakCompletion(true), 'awaitSpeakCompletion');
    await _safe<dynamic>(() => _tts.setQueueMode(0), 'setQueueMode');

    final engines = await _safe<List>(() => _tts.getEngines, 'getEngines');
    _engines = (engines ?? []).map((e) => e.toString()).toList();
    final de = await _safe<dynamic>(() => _tts.getDefaultEngine, 'getDefaultEngine');
    _defaultEngine = de?.toString();
    _selectedEngine = _defaultEngine;
    final mx = await _safe<int>(() => _tts.getMaxSpeechInputLength, 'getMaxSpeechInputLength');
    _maxInputLen = mx ?? 0;
    final langs = await _safe<List>(() => _tts.getLanguages, 'getLanguages');
    _languages = (langs ?? []).map((e) => e.toString()).toList();

    await _reloadVoices();
    if (_selectedVoice == null) {
      // 没有可枚举音色时，至少把语言设成中文
      final ok = await _safe<dynamic>(() => _tts.setLanguage(_language), 'setLanguage($_language)');
      _logLine('setLanguage($_language) => $ok');
    }
    await _applyParams();
    if (!mounted) return;
    setState(() {
      _status = _engines.isEmpty && _ttsServices.isEmpty
          ? '未发现系统 TTS 引擎（可点上方“系统 TTS 设置”查看/安装）'
          : '就绪';
    });
  }

  Future<void> _reloadVoices() async {
    final v = await _safe<List>(() => _tts.getVoices, 'getVoices');
    final dv = await _safe<Map>(() => _tts.getDefaultVoice, 'getDefaultVoice');
    final list = <Map<String, String>>[];
    if (v != null) {
      for (final raw in v) {
        if (raw is Map) {
          final m = <String, String>{};
          raw.forEach((k, val) => m[k.toString()] = val?.toString() ?? '');
          list.add(m);
        }
      }
    }
    list.sort((a, b) {
      int rank(Map<String, String> m) {
        final loc = m['locale'] ?? '';
        final net = m['network_required'] == '1' ? 1 : 0;
        if (loc.startsWith('zh-CN')) return 0 + net;
        if (loc.startsWith('zh')) return 2 + net;
        return 4 + net;
      }

      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (a['name'] ?? '').compareTo(b['name'] ?? '');
    });
    _voices = list;
    _defaultVoiceLine = dv == null || dv.isEmpty
        ? null
        : '${dv['name']} · ${dv['locale']} · ${dv['quality'] ?? ''} · ${(dv['network_required'] == '1') ? '需联网' : '离线'}';

    // 选中项：优先默认音色，其次第一个中文音色
    Map<String, String>? pick;
    if (dv != null && dv.isNotEmpty) {
      final name = dv['name']?.toString();
      final loc = dv['locale']?.toString();
      for (final m in list) {
        if (m['name'] == name && m['locale'] == loc) {
          pick = m;
          break;
        }
      }
    }
    pick ??= list.cast<Map<String, String>?>().firstWhere(
          (m) => (m!['locale'] ?? '').startsWith('zh'),
          orElse: () => list.isEmpty ? null : list.first,
        );
    _selectedVoice = pick;
    final chosen = _selectedVoice;
    if (chosen != null) {
      final ok = await _safe<dynamic>(
          () => _tts.setVoice({'name': chosen['name'] ?? '', 'locale': chosen['locale'] ?? ''}), 'setVoice');
      if (ok == 0) _logLine('setVoice 返回 0（该引擎不接受此音色）');
      final loc = chosen['locale'] ?? '';
      if (loc.isNotEmpty) _language = _pickLocale(loc);
    }
    _logLine('voices=${_voices.length} selected=${_selectedVoice?['name']}');
  }

  String _pickLocale(String loc) {
    if (loc.startsWith('zh')) return 'zh-CN';
    return loc;
  }

  Future<void> _applyParams() async {
    await _safe<dynamic>(() => _tts.setSpeechRate(_rate), 'setSpeechRate');
    await _safe<dynamic>(() => _tts.setPitch(_pitch), 'setPitch');
    await _safe<dynamic>(() => _tts.setVolume(_volume), 'setVolume');
  }

  Future<void> _switchEngine(String engine) async {
    if (_speaking) await _stop();
    _selectedEngine = engine;
    setState(() { _status = '切换引擎…'; });
    _logLine('setEngine($engine)');
    try {
      final r = await _tts.setEngine(engine).timeout(const Duration(seconds: 10));
      _logLine('setEngine => $r');
    } catch (e) {
      _logLine('setEngine 失败: $e');
      if (mounted) setState(() { _status = '切换引擎失败：$e'; });
      return;
    }
    await _safe<dynamic>(() => _tts.awaitSpeakCompletion(true), 'awaitSpeakCompletion');
    await _safe<dynamic>(() => _tts.setQueueMode(0), 'setQueueMode');
    await _reloadVoices();
    if (_selectedVoice == null) {
      await _safe<dynamic>(() => _tts.setLanguage(_language), 'setLanguage');
    }
    await _applyParams();
    if (mounted) setState(() { _status = '就绪（引擎：$engine）'; });
  }

  Future<void> _pickVoice(Map<String, String> v) async {
    if (_speaking) await _stop();
    _selectedVoice = v;
    if ((v['locale'] ?? '').isNotEmpty) _language = v['locale']!;
    final ok = await _safe<dynamic>(() => _tts.setVoice({'name': v['name']!, 'locale': v['locale']!}), 'setVoice');
    _logLine('setVoice(${v['name']}) => $ok');
    if (mounted) {
      setState(() {
        _status = ok == 1 ? '已选音色：${v['name']} (${v['locale']})' : '该引擎未接受此音色（返回值 $ok）';
      });
    }
  }

  Future<void> _setLanguage(String lang) async {
    _language = lang;
    final ok = await _safe<dynamic>(() => _tts.setLanguage(lang), 'setLanguage($lang)');
    _logLine('setLanguage($lang) => $ok');
    if (mounted) setState(() { _status = ok == 1 ? '语言已设为 $lang' : '该引擎不支持语言 $lang'; });
  }

  // ---------- 文本分块 ----------
  List<String> _splitText(String text) => splitForTts(text, _chunkMode, _maxInputLen);

  String _currentText() {
    if (_useCustom) return _customCtrl.text;
    if (_samples.isEmpty) return '';
    return _samples[_sampleIdx].text;
  }

  int _estimateChunks() => _splitText(_currentText()).length;

  // ---------- 播放 ----------
  Future<int> _speakOne(String text) async {
    final done = Completer<int>();
    _chunkDone = done;
    unawaited(_tts.speak(text).then((v) {
      if (!done.isCompleted) done.complete(v == 0 ? 0 : 1);
    }).catchError((e) {
      _logLine('speak 异常: $e');
      if (!done.isCompleted) done.complete(-1);
    }));
    final ms = (text.length * 600 + 15000).clamp(20000, 600000);
    int r;
    try {
      r = await done.future.timeout(Duration(milliseconds: ms), onTimeout: () => -3);
    } catch (_) {
      r = -1;
    }
    if (r == -3) {
      _logLine('块超时（${text.length} 字），停止');
      await _tts.stop();
    }
    if (identical(_chunkDone, done)) _chunkDone = null;
    return r;
  }

  Future<void> _play({int startChunk = 0, int offset = 0}) async {
    if (_speaking && !_paused) return;
    if (_engines.isEmpty && _ttsServices.isEmpty) {
      setState(() {
        _status = '未发现系统 TTS 引擎，无法朗读。请先安装/启用 TTS 引擎（可点①的“系统 TTS 设置”）';
      });
      return;
    }
    final chunks = _splitText(_currentText());
    if (chunks.isEmpty) {
      setState(() { _status = '没有可朗读的文本'; });
      return;
    }
    final starts = <int>[];
    var acc = 0;
    for (final c in chunks) {
      starts.add(acc);
      acc += c.length;
    }
    await _applyParams();
    await _safe<dynamic>(() => _tts.setQueueMode(0), 'setQueueMode');
    final s = ++_session;
    setState(() {
      _chunks = chunks;
      _chunkStarts = starts;
      _totalChars = acc;
      _speaking = true;
      _paused = false;
      _progressEvents = 0;
      _lastProgressChar = -1;
      if (startChunk == 0) {
        _completedChars = 0;
      }
      _status = '开始朗读：${chunks.length} 块 / $acc 字';
    });

    for (int i = startChunk; i < chunks.length; i++) {
      if (s != _session) return;
      final chunk = chunks[i];
      var sub = chunk;
      if (i == startChunk && offset > 0 && offset < chunk.length) {
        sub = chunk.substring(offset);
      }
      if (sub.trim().isEmpty) continue;
      if (mounted) {
        setState(() {
          _curChunk = i;
          _status = '朗读中：第 ${i + 1}/${chunks.length} 块（${sub.length} 字）';
        });
      }
      final r = await _speakOne(sub);
      if (s != _session) return;
      if (r != 1) {
        if (mounted) {
          setState(() {
            _speaking = false;
            _curChunk = -1;
            _status = r == 0
                ? '已停止'
                : r == -3
                    ? '超时（引擎无响应）'
                    : '朗读出错（返回值 $r）';
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _completedChars = starts[i] + chunk.length;
        });
      }
    }
    if (s == _session && mounted) {
      setState(() {
        _speaking = false;
        _paused = false;
        _curChunk = -1;
        _completedChars = _totalChars;
        _status = '读完：共 $_totalChars 字';
      });
    }
  }

  Future<void> _pause() async {
    if (!_speaking || _paused) return;
    _pauseChunk = _curChunk < 0 ? 0 : _curChunk;
    _pauseOffset = _lastProgressChar > 0 ? _lastProgressChar : 0;
    _session++;
    await _tts.stop();
    if (mounted) {
      setState(() {
        _speaking = false;
        _paused = true;
        _status = '已暂停（第 ${_pauseChunk + 1} 块，偏移 $_pauseOffset 字）';
      });
    }
  }

  Future<void> _resume() async {
    if (!_paused) return;
    setState(() { _paused = false; });
    await _play(startChunk: _pauseChunk, offset: _pauseOffset);
  }

  Future<void> _stop() async {
    _session++;
    await _tts.stop();
    if (!mounted) return;
    setState(() {
      _speaking = false;
      _paused = false;
      _curChunk = -1;
      _completedChars = 0;
      _status = '已停止';
    });
  }

  // ---------- 诊断 ----------
  String _diagText() {
    final zh = _voices.where((v) => (v['locale'] ?? '').startsWith('zh')).toList();
    final zhOffline = zh.where((v) => v['network_required'] != '1').length;
    return [
      '机型: $_deviceLine',
      'TTS 服务(包管理器): ${_ttsServices.isEmpty ? "（无）" : _ttsServices.join(", ")}',
      '引擎列表: ${_engines.isEmpty ? "（无）" : _engines.join(", ")}',
      '默认引擎: ${_defaultEngine ?? "（无）"}',
      '当前引擎: ${_selectedEngine ?? "（无）"}',
      'maxInputLength: $_maxInputLen',
      '语言数: ${_languages.length} (${_languages.take(20).join(",")})',
      '音色总数: ${_voices.length}，中文音色: ${zh.length}（离线 $zhOffline）',
      '默认音色: ${_defaultVoiceLine ?? "（无）"}',
      '当前音色: ${_selectedVoice == null ? "（未设置）" : "${_selectedVoice!['name']} · ${_selectedVoice!['locale']} · ${_selectedVoice!['quality']} · ${_selectedVoice!['network_required'] == '1' ? '需联网' : '离线'}"}',
      '当前参数: 语速=$_rate(=${_rate * 2}倍) 音高=$_pitch 音量=$_volume 分块=$_chunkMode 语言=$_language',
      '进度事件: $_progressEvents',
    ].join('\n');
  }

  Future<void> _copyDiag() async {
    final txt = '${_diagText()}\n\n--- 事件日志 ---\n${_log.join("\n")}';
    await Clipboard.setData(ClipboardData(text: txt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('诊断信息已复制')));
  }

  // ---------- UI ----------
  @override
  Widget build(BuildContext context) {
    final zhVoices = _voices.where((v) => (v['locale'] ?? '').startsWith('zh')).toList();
    final progress = _totalChars <= 0 ? 0.0 : (_completedChars / _totalChars).clamp(0.0, 1.0);
    final text = _currentText();

    return Scaffold(
      appBar: AppBar(
        title: const Text('TTS 测试（系统朗读）'),
        actions: [
          IconButton(tooltip: '复制诊断', onPressed: _copyDiag, icon: const Icon(Icons.copy_all)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
        children: [
          _card(
            title: '① 诊断',
            children: [
              Text(_deviceLine, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 4),
              Text('引擎（${_engines.length}）：${_engines.isEmpty ? '无' : _engines.join('、')}',
                  style: const TextStyle(fontSize: 13)),
              Text('包管理器可见 TTS 服务：${_ttsServices.isEmpty ? '无' : _ttsServices.join('、')}',
                  style: const TextStyle(fontSize: 13)),
              Text('默认引擎：${_defaultEngine ?? '无'} · maxInputLength=$_maxInputLen · 语言数=${_languages.length}',
                  style: const TextStyle(fontSize: 13)),
              Text('语音 ${_voices.length} 个（中文 ${zhVoices.length}，离线 ${zhVoices.where((v) => v['network_required'] != '1').length}）',
                  style: const TextStyle(fontSize: 13)),
              if (_defaultVoiceLine != null)
                Text('默认音色：$_defaultVoiceLine', style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await _native.invokeMethod('openTtsSettings');
                      } catch (e) {
                        _logLine('openTtsSettings 失败: $e');
                      }
                    },
                    icon: const Icon(Icons.settings, size: 18),
                    label: const Text('系统 TTS 设置'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _copyDiag,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('复制诊断'),
                  ),
                ],
              ),
            ],
          ),
          if (_engines.isNotEmpty)
            _card(
              title: '② 引擎',
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _engines.contains(_selectedEngine) ? _selectedEngine : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '选择引擎'),
                  items: _engines.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) {
                    if (v != null && v != _selectedEngine) _switchEngine(v);
                  },
                ),
              ],
            ),
          _card(
            title: '③ 音色与语言',
            children: [
              Row(
                children: [
                  FilterChip(
                    label: Text('只看中文（${zhVoices.length}）'),
                    selected: _zhOnly,
                    onSelected: (v) => setState(() => _zhOnly = v),
                  ),
                  const SizedBox(width: 8),
                  Text('共 ${_voices.length} 个音色', style: const TextStyle(fontSize: 12)),
                ],
              ),
              const SizedBox(height: 4),
              if (_voices.isEmpty)
                const Text('当前引擎没有可枚举的音色（voice list 为空）', style: TextStyle(fontSize: 13, color: Colors.orange))
              else
                InkWell(
                  onTap: _voices.isEmpty ? null : () => _showVoicePicker(),
                  child: InputDecorator(
                    decoration: const InputDecoration(labelText: '选择音色', suffixIcon: Icon(Icons.arrow_drop_down)),
                    child: Text(
                      _selectedVoice == null
                          ? '（未选择）'
                          : '${_selectedVoice!['name']} · ${_selectedVoice!['locale']} · ${_selectedVoice!['quality']} · ${_selectedVoice!['network_required'] == '1' ? '需联网' : '离线'} · ${_selectedVoice!['features']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Text('语言：', style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: _langOptions().contains(_language) ? _language : null,
                    items: _langOptions().map((l) => DropdownMenuItem(value: l, child: Text(l))).toList(),
                    onChanged: (v) {
                      if (v != null) _setLanguage(v);
                    },
                  ),
                ],
              ),
            ],
          ),
          _card(
            title: '④ 可调参数',
            children: [
              _slider('语速（0.5 = 正常 1.0×）', _rate, 0.25, 1.5, (v) => _rate = v, display: '${_rate.toStringAsFixed(2)}（${(_rate * 2).toStringAsFixed(2)}×）'),
              _slider('音高（0.5–2.0）', _pitch, 0.5, 2.0, (v) => _pitch = v, display: _pitch.toStringAsFixed(2)),
              _slider('音量（0–1）', _volume, 0.0, 1.0, (v) => _volume = v, display: _volume.toStringAsFixed(2)),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'whole', label: Text('整段')),
                  ButtonSegment(value: 'para', label: Text('按段≈320字')),
                  ButtonSegment(value: 'sentence', label: Text('按句')),
                ],
                selected: {_chunkMode},
                onSelectionChanged: (v) {
                  setState(() {
                    _chunkMode = v.first;
                  });
                },
              ),
              const SizedBox(height: 6),
              Text('当前文本将切成 ${_estimateChunks()} 块', style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
          _card(
            title: '⑤ 测试内容（真实日报条目）',
            children: [
              DropdownButtonFormField<int>(
                initialValue: _useCustom ? -1 : _sampleIdx,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '选择片段'),
                items: [
                  for (int i = 0; i < _samples.length; i++)
                    DropdownMenuItem(value: i, child: Text(_samples[i].label, overflow: TextOverflow.ellipsis)),
                  const DropdownMenuItem(value: -1, child: Text('自定义文本（可粘贴）')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    if (v == -1) {
                      _useCustom = true;
                    } else {
                      _useCustom = false;
                      _sampleIdx = v;
                    }
                  });
                },
              ),
              const SizedBox(height: 6),
              if (_useCustom)
                TextField(
                  controller: _customCtrl,
                  maxLines: 6,
                  minLines: 3,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '粘贴任意文本（中英混排都行）',
                  ),
                  onChanged: (_) => setState(() {}),
                )
              else
                Container(
                  constraints: const BoxConstraints(maxHeight: 220),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(text, style: const TextStyle(fontSize: 13, height: 1.5)),
                  ),
                ),
              const SizedBox(height: 4),
              Text('字数：${text.length}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
          _card(
            title: '⑥ 播放',
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: (_speaking && !_paused) ? null : () => _play(),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('朗读'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _paused ? _resume : (_speaking ? _pause : null),
                    icon: Icon(_paused ? Icons.play_circle : Icons.pause),
                    label: Text(_paused ? '继续' : '暂停'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _speaking || _paused ? _stop : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('停止'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 4),
              Text(
                '$_status${
                  _speaking || _paused ? '  [块 ${_curChunk + 1}/${_chunks.length} · 已读 $_completedChars/$_totalChars 字 · 进度事件 $_progressEvents]' : ''
                }',
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
          _card(
            title: '⑦ 事件日志（最近 8 条）',
            children: [
              SelectableText(
                _log.isEmpty ? '（空）' : _log.sublist(_log.length > 8 ? _log.length - 8 : 0).join('\n'),
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace', height: 1.4),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<String> _langOptions() {
    final set = <String>{'zh-CN', 'zh-TW', 'zh-HK', 'en-US', ..._languages};
    final list = set.toList();
    list.sort();
    return list;
  }

  Widget _card({required String title, required List<Widget> children}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> onChanged,
      {required String display}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            Text(display, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: ((max - min) / 0.05).round(),
          onChanged: (v) {
            setState(() {
              if (label.startsWith('语速')) _rate = v;
              if (label.startsWith('音高')) _pitch = v;
              if (label.startsWith('音量')) _volume = v;
            });
            unawaited(_applyParams());
          },
        ),
      ],
    );
  }

  void _showVoicePicker() {
    final filtered = _voices.where((v) => !_zhOnly || (v['locale'] ?? '').startsWith('zh')).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        String q = '';
        return StatefulBuilder(builder: (ctx, setSheet) {
          final list = q.isEmpty
              ? filtered
              : filtered
                  .where((v) =>
                      (v['name'] ?? '').toLowerCase().contains(q.toLowerCase()) ||
                      (v['locale'] ?? '').toLowerCase().contains(q.toLowerCase()))
                  .toList();
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.7,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '搜索音色 / 语言',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setSheet(() => q = v),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Text('${list.length} 个', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const Spacer(),
                    Text(_zhOnly ? '仅中文（关掉左上角“只看中文”可看全部）' : '全部音色',
                        style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ]),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final v = list[i];
                      final sel = _selectedVoice != null &&
                          _selectedVoice!['name'] == v['name'] &&
                          _selectedVoice!['locale'] == v['locale'];
                      return ListTile(
                        dense: true,
                        selected: sel,
                        title: Text(v['name'] ?? '', style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          '${v['locale']} · ${v['quality']} · ${v['network_required'] == '1' ? '需联网' : '离线'}${(v['features'] ?? '').isNotEmpty && v['features'] != '' ? ' · ${v['features']}' : ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: sel ? const Icon(Icons.check, size: 18) : null,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _pickVoice(v);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        });
      },
    );
  }
}
