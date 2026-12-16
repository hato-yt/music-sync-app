import 'dart:math' as math;

/// 0..length-1 のインデックス順列をランダムに並べて返す。
///
/// [firstIndex] に有効なインデックスを渡すとそれを先頭に固定し、
/// 残りをランダムに並べる。null の場合は全体をランダムに並べる。
/// その際 [avoidFirstIndex] が有効なら、先頭がその値にならないようにする
/// （length が 1 以下の場合は並べ替えできないためそのまま返す）。
List<int> shuffledOrder(
  int length, {
  int? firstIndex,
  int? avoidFirstIndex,
  math.Random? random,
}) {
  final indices = List<int>.generate(length, (i) => i);
  if (length <= 1) {
    return indices;
  }
  final rng = random ?? math.Random();
  final pinned = firstIndex != null && firstIndex >= 0 && firstIndex < length
      ? firstIndex
      : null;
  if (pinned == null) {
    indices.shuffle(rng);
    final head = indices.first;
    if (head == avoidFirstIndex) {
      indices[0] = indices[length - 1];
      indices[length - 1] = head;
    }
    return indices;
  }
  indices.remove(pinned);
  indices.shuffle(rng);
  indices.insert(0, pinned);
  return indices;
}
