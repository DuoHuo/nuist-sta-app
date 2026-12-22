import 'package:flutter/foundation.dart';

/// 一张卡片的逻辑位置和尺寸偏好。0 表示由卡片提供默认值。
typedef WindowsSlot = ({
  String id,
  bool right,
  int span,
  int height,
  bool hidden,
});

/// Windows 概览的用户偏好。窗口缩放时只计算实际宽度，不回写偏好。
@immutable
class WindowsLayout {
  const WindowsLayout({this.slots = const [], this.split});

  final List<WindowsSlot> slots;
  final double? split;

  /// 按屏幕可用宽度提升过窄的卡片到下一档，保持原始尺寸偏好。
  static int fitSpan(
    int requested,
    double width,
    double minimum, {
    double gap = 14,
  }) {
    for (final span in const [1, 2]) {
      if (requested <= span && (width + gap) * span / 4 - gap >= minimum) {
        return span;
      }
    }
    return 4;
  }

  /// 迁移已保存的顺序，丢弃失效模块，补充新增卡片。
  WindowsLayout reconcile(List<WindowsSlot> defaults) {
    final remaining = {for (final slot in defaults) slot.id: slot};
    return WindowsLayout(
      split: split,
      slots: [
        for (final slot in slots)
          if (remaining.remove(slot.id) != null) slot,
        ...remaining.values,
      ],
    );
  }

  /// 拖到另一张卡片的位置或指定栏的末尾。
  WindowsLayout move(String id, {required bool right, String? target}) {
    final from = slots.indexWhere((e) => e.id == id);
    if (from < 0 || id == target) return this;
    final copy = [...slots];
    final to = copy.indexWhere((e) => e.id == target);
    final before = copy.removeAt(from);
    final insert = to < 0
        ? copy.length
        : to > from && before.right != right
        ? to - 1
        : to;
    copy.insert(insert, (
      id: id,
      right: right,
      span: before.span,
      height: before.height,
      hidden: before.hidden,
    ));
    return WindowsLayout(split: split, slots: copy);
  }

  /// 单卡调整不改变其他卡片的尺寸、所在列或可见性。
  WindowsLayout change(String id, {int? span, int? height, bool? hidden}) =>
      WindowsLayout(
        split: split,
        slots: [
          for (final s in slots)
            if (s.id == id)
              (
                id: id,
                right: s.right,
                span: span ?? s.span,
                height: height ?? s.height,
                hidden: hidden ?? s.hidden,
              )
            else
              s,
        ],
      );

  Map<String, Object?> toJson() => {
    'split': split,
    'slots': [
      for (final s in slots)
        {
          'id': s.id,
          'right': s.right,
          'span': s.span,
          'height': s.height,
          'hidden': s.hidden,
        },
    ],
  };

  static WindowsLayout fromJson(Object? raw) {
    if (raw is! Map) return const WindowsLayout();
    final split = raw['split'];
    final list = raw['slots'];
    final seen = <String>{};
    final slots = <WindowsSlot>[];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final id = item['id'];
        if (id is! String || id.isEmpty || !seen.add(id)) continue;
        final span = item['span'];
        final height = item['height'];
        slots.add((
          id: id,
          right: item['right'] == true,
          span: span is int && const [1, 2, 4].contains(span) ? span : 0,
          height: height is int && height >= 80 && height <= 900 ? height : 0,
          hidden: item['hidden'] == true,
        ));
      }
    }
    return WindowsLayout(
      slots: slots,
      split: split is num && split.isFinite
          ? split.clamp(0.25, 0.75).toDouble()
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WindowsLayout &&
      split == other.split &&
      listEquals(slots, other.slots);
  @override
  int get hashCode => Object.hash(split, Object.hashAll(slots));
}
