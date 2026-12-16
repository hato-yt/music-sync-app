import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_sync_player/services/shuffle_order.dart';

void main() {
  test('すべてのインデックスがちょうど1回ずつ含まれる順列を返す', () {
    for (var length = 1; length <= 40; length++) {
      final order = shuffledOrder(length, random: Random(length * 7));
      expect(order.length, length);
      expect(order.toSet(), equals({...Iterable<int>.generate(length, (i) => i)}));
    }
  });

  test('firstIndex を先頭に固定し、残りをランダムに並べる', () {
    final order = shuffledOrder(10, firstIndex: 7, random: Random(1));
    expect(order.first, 7);
    expect(order.toSet(), equals({...Iterable<int>.generate(10, (i) => i)}));
    expect(order.indexOf(7), 0);
  });

  test('firstIndex が範囲外や負の値なら全体をシャッフルする', () {
    final tooLarge = shuffledOrder(5, firstIndex: 99, random: Random(1));
    expect(
      tooLarge.toSet(),
      equals({...Iterable<int>.generate(5, (i) => i)}),
    );
    final negative = shuffledOrder(5, firstIndex: -1, random: Random(1));
    expect(
      negative.toSet(),
      equals({...Iterable<int>.generate(5, (i) => i)}),
    );
  });

  test('avoidFirstIndex に指定した曲は先頭に来ない', () {
    for (var length = 2; length <= 30; length++) {
      final avoid = length - 1;
      for (var seed = 0; seed < 50; seed++) {
        final order = shuffledOrder(
          length,
          avoidFirstIndex: avoid,
          random: Random(seed),
        );
        expect(order.first, isNot(avoid));
      }
    }
  });

  test('同一シードでは同じ結果を返す', () {
    final a = shuffledOrder(20, random: Random(123));
    final b = shuffledOrder(20, random: Random(123));
    expect(a, equals(b));
  });

  test('長さ0は空、長さ1はavoidFirstIndexを無視して[0]', () {
    expect(shuffledOrder(0), isEmpty);
    expect(shuffledOrder(1, avoidFirstIndex: 0), equals([0]));
    expect(shuffledOrder(1, firstIndex: 0), equals([0]));
  });
}
