/// 文本切块：把朗读文本切成适合 TTS 引擎的块。
/// 抽成纯函数便于单测（见 test/chunking_test.dart）。
library;

/// 按中文/英文句末标点与换行断句，保留标点。
List<String> sentences(String text) {
  final out = <String>[];
  final re = RegExp(r'[^。！？!?；;…\n]+[。！？!?；;…\n]*');
  for (final m in re.allMatches(text)) {
    final s = m.group(0)!.trim();
    if (s.isNotEmpty) out.add(s);
  }
  if (out.isEmpty) {
    final t = text.trim();
    if (t.isNotEmpty) out.add(t);
  }
  return out;
}

/// 单句超长时按逗号/空格/硬切拆开。
List<String> _hardSplit(String s, int limit) {
  final out = <String>[];
  var t = s;
  while (t.length > limit) {
    var cut = limit;
    final head = t.substring(0, limit);
    final m = RegExp(r'[，,、：:\s]').allMatches(head);
    if (m.isNotEmpty && m.last.end > limit ~/ 2) cut = m.last.end;
    out.add(t.substring(0, cut).trim());
    t = t.substring(cut).trim();
  }
  if (t.isNotEmpty) out.add(t);
  return out;
}

/// 把小句合并成不超过 limit 的块。
List<String> mergeSentences(List<String> sents, int limit) {
  final out = <String>[];
  final buf = StringBuffer();
  void flush() {
    final s = buf.toString().trim();
    if (s.isNotEmpty) out.add(s);
    buf.clear();
  }

  for (final s in sents) {
    if (s.length > limit) {
      flush();
      out.addAll(_hardSplit(s, limit));
      continue;
    }
    if (buf.isNotEmpty && buf.length + s.length > limit) flush();
    buf.write(s);
  }
  flush();
  return out;
}

/// mode: 'whole' | 'para' | 'sentence'
List<String> splitForTts(String text, String mode, int maxInputLen) {
  final t = text.trim();
  if (t.isEmpty) return [];
  final sents = sentences(t);
  if (mode == 'sentence') return sents;
  if (mode == 'whole') {
    final limit = (maxInputLen > 200 ? maxInputLen : 4000) - 100;
    if (t.length <= limit) return [t];
    return mergeSentences(sents, limit);
  }
  return mergeSentences(sents, 320);
}
