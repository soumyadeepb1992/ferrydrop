import 'dart:convert';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:test/test.dart';

void main() {
  group('safeFileName', () {
    const cases = {
      'holiday.jpg': 'holiday.jpg',
      'छुट्टी 🌴.jpg': 'छुट्टी 🌴.jpg',
      '.gitignore': '.gitignore',
      '../../etc/passwd': 'passwd',
      r'..\..\Windows\system.ini': 'system.ini',
      '/absolute.txt': 'absolute.txt',
      '..': 'file',
      '.': 'file',
      '': 'file',
      '   ': 'file',
      'folder/': 'file',
      'what?.txt': 'what_.txt',
      'notes.txt:hidden': 'notes.txt_hidden',
      'a\x00b\n.txt': 'a_b_.txt',
      'photo\u202Egpj.exe': 'photo_gpj.exe',
      'trailing. . ': 'trailing',
      'CON': '_CON',
      'nul.txt': '_nul.txt',
      'com1 .txt': '_com1 .txt',
      'console.txt': 'console.txt',
    };
    cases.forEach((input, expected) {
      test('${jsonEncode(input)} becomes ${jsonEncode(expected)}', () {
        expect(safeFileName(input), expected);
      });
    });

    test('shortens a long name but keeps its extension', () {
      final name = safeFileName('${'🌴' * 200}.jpeg');
      expect(utf8.encode(name).length, lessThanOrEqualTo(maxFileNameBytes));
      expect(name, endsWith('🌴.jpeg'));
      expect(name, isNot(contains('\uFFFD')));
    });

    test('shortens a long name that has a dot near the start', () {
      final name = safeFileName('a.${'b' * 400}');
      expect(utf8.encode(name).length, maxFileNameBytes);
    });
  });

  group('safeRelativePath', () {
    test('keeps folders and cleans each segment', () {
      expect(safeRelativePath('Trip/day 1/what?.jpg'), [
        'Trip',
        'day 1',
        'what_.jpg',
      ]);
      expect(safeRelativePath(r'Trip\.\a.jpg'), ['Trip', 'a.jpg']);
    });

    for (final path in [
      '../secret',
      'Trip/../../secret',
      r'Trip\..\secret',
      'Trip/.. /secret',
      '/etc/passwd',
      r'\\server\share',
      r'C:\Windows',
      'C:secret',
      '',
      '.',
      './',
    ]) {
      test('refuses ${jsonEncode(path)}', () {
        expect(() => safeRelativePath(path), throwsFormatException);
      });
    }
  });

  group('availableFileName', () {
    test('keeps a free name', () {
      expect(availableFileName('a.jpg', (_) => false), 'a.jpg');
    });

    test('numbers a taken name before its extension', () {
      final taken = {'a.jpg', 'a (1).jpg', '.env'};
      expect(availableFileName('a.jpg', taken.contains), 'a (2).jpg');
      expect(availableFileName('.env', taken.contains), '.env (1)');
    });
  });
}
