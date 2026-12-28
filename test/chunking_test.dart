import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tts_probe/chunking.dart';

void main() {
  final List<dynamic> samples =
      jsonDecode(File('assets/samples.json').readAsStringSync()) as List<dynamic>;
  final nami = samples[2]['text'] as String; // 1623 字，中英混排
  final shortText = samples[1]['text'] as String; // 50 字
  final overview = samples[0]['text'] as String; // 283 字

  test('sentences keeps punctuation and splits on newline', () {
    final s = sentences('第一句。第二句！Third sentence? 第三句\n第四句');
    expect(s.length, 5);
    expect(s.first, '第一句。');
    expect(s[1], '第二句！');
  });

  test('whole mode keeps short text in a single chunk', () {
    expect(splitForTts(shortText, 'whole', 4000).length, 1);
    expect(splitForTts(nami, 'whole', 4000).length, 1);
    expect(splitForTts(overview, 'whole', 4000).length, 1);
  });

  test('whole mode respects maxInputLen when text is too long', () {
    final chunks = splitForTts(nami, 'whole', 500);
    expect(chunks.length, greaterThan(1));
    for (final c in chunks) {
      expect(c.length, lessThanOrEqualTo(400));
      expect(c.trim(), isNotEmpty);
    }
    // 内容不丢（忽略空白）
    expect(chunks.join().replaceAll(RegExp(r'\s'), ''), nami.replaceAll(RegExp(r'\s'), ''));
  });

  test('para mode: all chunks <= 320 chars and content preserved', () {
    for (final text in [nami, overview, shortText]) {
      final chunks = splitForTts(text, 'para', 4000);
      for (final c in chunks) {
        expect(c.length, lessThanOrEqualTo(320));
        expect(c.trim(), isNotEmpty);
      }
      expect(chunks.join().replaceAll(RegExp(r'\s'), ''), text.replaceAll(RegExp(r'\s'), ''));
    }
    expect(splitForTts(shortText, 'para', 4000).length, 1);
    expect(splitForTts(nami, 'para', 4000).length, greaterThan(4));
  });

  test('sentence mode: one chunk per sentence', () {
    final sents = sentences(nami);
    final chunks = splitForTts(nami, 'sentence', 4000);
    expect(chunks.length, sents.length);
    // 中英混排里的句点/小数点不被误切：数字 3.12 保持完整
    expect(chunks.any((c) => c.contains('3.12')), isTrue);
  });

  test('empty text yields no chunks', () {
    expect(splitForTts('   ', 'para', 4000), isEmpty);
  });
}
