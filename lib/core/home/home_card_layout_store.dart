import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../academic_mode.dart';
import '../app_directories.dart';
import '../app_manifest.dart';
import '../logging/app_log.dart';

/// 半宽卡片行的左右槽位。
enum HalfSlotSide { left, right }

/// 首页主列表中的一个有序渲染区块。
@immutable
sealed class HomeSection {
  const HomeSection();

  Map<String, Object?> toJson();

  static HomeSection? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    switch (type) {
      case 'weather':
        return const HomeWeatherSection();
      case 'full':
        final id = raw['id'];
        if (id is! String || id.isEmpty) return null;
        return HomeFullCardSection(id);
      case 'half':
        final rawLeft = raw['left'];
        final rawRight = raw['right'];
        final left = rawLeft is String && rawLeft.isNotEmpty ? rawLeft : null;
        final right = rawRight is String && rawRight.isNotEmpty
            ? rawRight
            : null;
        if (left == null && right == null) return null;
        if (left != null && left == right) {
          return HomeHalfRowSection(leftId: left);
        }
        return HomeHalfRowSection(leftId: left, rightId: right);
      case 'grid':
        return const HomeGridSection();
      default:
        return null;
    }
  }
}

/// 首页校园天气实况卡片区块（不可缩放，可上下移动或移除/恢复）。
@immutable
final class HomeWeatherSection extends HomeSection {
  const HomeWeatherSection();

  @override
  Map<String, Object?> toJson() => const {'type': 'weather'};

  @override
  bool operator ==(Object other) => other is HomeWeatherSection;

  @override
  int get hashCode => 'weather'.hashCode;
}

/// 独占整行（100% 宽度）的一张首页卡片。
@immutable
final class HomeFullCardSection extends HomeSection {
  const HomeFullCardSection(this.appId);

  final String appId;

  @override
  Map<String, Object?> toJson() => {'type': 'full', 'id': appId};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeFullCardSection && other.appId == appId;

  @override
  int get hashCode => Object.hash('full', appId);
}

/// 半宽双槽行（50% + 50%，每个槽位严格 1:1 正方形）。
///
/// 至少一侧非空；允许单张半宽卡片自由停留在左侧或右侧，另一侧为空槽。
@immutable
final class HomeHalfRowSection extends HomeSection {
  const HomeHalfRowSection({this.leftId, this.rightId})
    : assert(leftId != null || rightId != null),
      assert(leftId == null || leftId != rightId);

  final String? leftId;
  final String? rightId;

  /// 左右两槽是否都已放置卡片。
  bool get isPaired => leftId != null && rightId != null;

  /// 是否仍有空槽位。
  bool get hasEmptySlot => leftId == null || rightId == null;

  /// 读取指定侧的卡片 id。
  String? idAt(HalfSlotSide side) =>
      side == HalfSlotSide.left ? leftId : rightId;

  /// 该行是否包含指定卡片 id。
  bool contains(String appId) => leftId == appId || rightId == appId;

  /// 返回指定卡片所在侧；不在本行返回 `null`。
  HalfSlotSide? sideOf(String appId) {
    if (leftId == appId) return HalfSlotSide.left;
    if (rightId == appId) return HalfSlotSide.right;
    return null;
  }

  /// 替换指定侧的卡片 id；若两侧都变为空则返回 `null`。
  HomeHalfRowSection? withSlot(HalfSlotSide side, String? id) {
    final nextLeft = side == HalfSlotSide.left ? id : leftId;
    final nextRight = side == HalfSlotSide.right ? id : rightId;
    if (nextLeft == null && nextRight == null) return null;
    return HomeHalfRowSection(leftId: nextLeft, rightId: nextRight);
  }

  /// 移除指定卡片；若该行因此变空则返回 `null`。
  HomeHalfRowSection? without(String appId) {
    final nextLeft = leftId == appId ? null : leftId;
    final nextRight = rightId == appId ? null : rightId;
    if (nextLeft == null && nextRight == null) return null;
    return HomeHalfRowSection(leftId: nextLeft, rightId: nextRight);
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'half',
    'left': leftId,
    'right': rightId,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeHalfRowSection &&
          other.leftId == leftId &&
          other.rightId == rightId;

  @override
  int get hashCode => Object.hash('half', leftId, rightId);
}

/// 首页小程序启动宫格整体区块（不可缩放、不可删除，可参与整体排序）。
@immutable
final class HomeGridSection extends HomeSection {
  const HomeGridSection();

  @override
  Map<String, Object?> toJson() => const {'type': 'grid'};

  @override
  bool operator ==(Object other) => other is HomeGridSection;

  @override
  int get hashCode => 'grid'.hashCode;
}

/// 已隐藏首页卡片的记录，保留隐藏前的尺寸偏好及隐藏来源以便恢复。
@immutable
class HiddenHomeCard {
  const HiddenHomeCard({
    required this.id,
    this.preferredSize = HomeCardSize.full,
    this.autoHidden = false,
  });

  final String id;
  final HomeCardSize preferredSize;

  /// 是否由培养层次切换自动隐藏（`false` 表示用户手动删除，切回本科生时不自动恢复）。
  final bool autoHidden;

  HiddenHomeCard copyWith({HomeCardSize? preferredSize, bool? autoHidden}) =>
      HiddenHomeCard(
        id: id,
        preferredSize: preferredSize ?? this.preferredSize,
        autoHidden: autoHidden ?? this.autoHidden,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'size': preferredSize.name,
    if (autoHidden) 'autoHidden': true,
  };

  static HiddenHomeCard? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final sizeName = raw['size'];
    final size = HomeCardSize.values.firstWhere(
      (s) => s.name == sizeName,
      orElse: () => HomeCardSize.full,
    );
    return HiddenHomeCard(
      id: id,
      preferredSize: size,
      autoHidden: raw['autoHidden'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HiddenHomeCard &&
          other.id == id &&
          other.preferredSize == preferredSize &&
          other.autoHidden == autoHidden;

  @override
  int get hashCode => Object.hash(id, preferredSize, autoHidden);
}

/// 首页整体布局配置（Schema v3，向下兼容 v1/v2 JSON 读取）。
@immutable
class HomeCardLayout {
  const HomeCardLayout({
    this.sections = const [],
    this.hiddenCards = const [],
    this.weatherHidden = false,
    this.gridOrder = const [],
    this.hiddenGridIds = const {},
    this.autoHiddenGridIds = const {},
  });

  static const int currentVersion = 3;

  /// 按用户展示顺序排列的首页渲染区块（包含天气、卡片行与恰好一个 [HomeGridSection]）。
  final List<HomeSection> sections;

  /// 已隐藏的小程序首页卡片（保留尺寸偏好）。
  final List<HiddenHomeCard> hiddenCards;

  /// 校园天气卡片是否已被用户隐藏。
  final bool weatherHidden;

  /// 首页宫格小程序的用户顺序。
  final List<String> gridOrder;

  /// 已从首页宫格隐藏的小程序 id。
  final Set<String> hiddenGridIds;

  /// 由培养层次切换自动隐藏的宫格小程序 id（始终为 [hiddenGridIds] 的子集）。
  ///
  /// 切回支持该小程序的模式时仅自动恢复本集合内的项；用户手动删除的项不在此集合中，
  /// 切换模式时保持隐藏。
  final Set<String> autoHiddenGridIds;

  /// 天气卡片当前是否在首页可见。
  bool get hasWeatherSection => sections.any((s) => s is HomeWeatherSection);

  /// 根据注册表与当前培养层次生成默认布局：
  /// - 顶部为校园天气卡片；
  /// - 首页卡片按 [HomeCardContribution.defaultOrder] 升序排列（同权重保注册序）；
  /// - 相邻默认 `compact` 卡片成对并排，孤立 `compact` 居左留右空槽；
  /// - 默认隐藏或当前模式不支持的卡片放入 [hiddenCards]（后者标记 `autoHidden: true`）；
  /// - 当前模式不支持的宫格小程序同时记入 [hiddenGridIds] 与 [autoHiddenGridIds]；
  /// - 小程序宫格区块位于最下方。
  factory HomeCardLayout.defaultFor(
    Iterable<AppManifest> apps, {
    AcademicTrack track = AcademicTrack.undergraduate,
  }) {
    final entries = <(int index, AppManifest app, HomeCardContribution card)>[];
    var index = 0;
    for (final app in apps) {
      final card = app.effectiveHomeCard;
      if (card != null) {
        entries.add((index, app, card));
      }
      index++;
    }
    entries.sort((a, b) {
      final order = a.$3.defaultOrder.compareTo(b.$3.defaultOrder);
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });

    final visibleCards = <(String id, HomeCardSize size)>[];
    final hidden = <HiddenHomeCard>[];
    for (final (_, app, card) in entries) {
      final resolved = card.resolveSize(card.defaultSize);
      if (!card.defaultVisible) {
        hidden.add(HiddenHomeCard(id: app.id, preferredSize: resolved));
      } else if (!app.supportsTrack(track)) {
        hidden.add(
          HiddenHomeCard(id: app.id, preferredSize: resolved, autoHidden: true),
        );
      } else {
        visibleCards.add((app.id, resolved));
      }
    }

    final sections = <HomeSection>[
      const HomeWeatherSection(),
      ..._packCardsIntoSections(visibleCards),
      const HomeGridSection(),
    ];

    final autoHiddenGrid = <String>{
      for (final app in apps)
        if (app.showInHomeGrid && !app.supportsTrack(track)) app.id,
    };

    return HomeCardLayout(
      sections: List.unmodifiable(sections),
      hiddenCards: List.unmodifiable(hidden),
      weatherHidden: false,
      gridOrder: List.unmodifiable([
        for (final app in apps)
          if (app.showInHomeGrid) app.id,
      ]),
      hiddenGridIds: Set.unmodifiable(autoHiddenGrid),
      autoHiddenGridIds: Set.unmodifiable(autoHiddenGrid),
    );
  }

  /// 与当前注册表对齐：
  /// - 剔除已下线或不再提供首页卡片的项；
  /// - 将卡片尺寸收敛到 [HomeCardContribution.supportedSizes] 内；
  /// - 保证 [HomeWeatherSection] 未被隐藏时存在且唯一（旧版迁移自动置顶）；
  /// - 保证 [HomeGridSection] 有且仅有 1 个；
  /// - 将新增默认可见卡片插入到 [HomeGridSection] 之前，新增默认隐藏卡片追加到 [hiddenCards]；
  /// - 对齐宫格小程序顺序与隐藏集合。
  HomeCardLayout reconcile(Iterable<AppManifest> apps) {
    final available = <String, (int index, HomeCardContribution card)>{};
    final availableGridIds = <String>[];
    var index = 0;
    for (final app in apps) {
      final card = app.effectiveHomeCard;
      if (card != null) {
        available[app.id] = (index, card);
      }
      if (app.showInHomeGrid) {
        availableGridIds.add(app.id);
      }
      index++;
    }

    final seenCards = <String>{};
    final nextSections = <HomeSection>[];
    var hasWeather = false;
    var hasGrid = false;

    for (final section in sections) {
      switch (section) {
        case HomeWeatherSection():
          if (!hasWeather) {
            nextSections.add(const HomeWeatherSection());
            hasWeather = true;
          }
        case HomeGridSection():
          if (!hasGrid) {
            nextSections.add(const HomeGridSection());
            hasGrid = true;
          }
        case HomeFullCardSection(:final appId):
          final entry = available[appId];
          if (entry == null || !seenCards.add(appId)) continue;
          final resolved = entry.$2.resolveSize(HomeCardSize.full);
          if (resolved == HomeCardSize.compact) {
            nextSections.add(HomeHalfRowSection(leftId: appId));
          } else {
            nextSections.add(HomeFullCardSection(appId));
          }
        case HomeHalfRowSection(:final leftId, :final rightId):
          String? validHalf(String? id) {
            if (id == null) return null;
            final entry = available[id];
            if (entry == null || !seenCards.add(id)) return null;
            return id;
          }

          final l = validHalf(leftId);
          final r = validHalf(rightId);
          final lCompact =
              l != null &&
              available[l]!.$2.resolveSize(HomeCardSize.compact) ==
                  HomeCardSize.compact;
          final rCompact =
              r != null &&
              available[r]!.$2.resolveSize(HomeCardSize.compact) ==
                  HomeCardSize.compact;

          if (l != null && !lCompact) {
            nextSections.add(HomeFullCardSection(l));
          }
          final keepLeft = lCompact ? l : null;
          final keepRight = rCompact ? r : null;
          if (keepLeft != null || keepRight != null) {
            nextSections.add(
              HomeHalfRowSection(leftId: keepLeft, rightId: keepRight),
            );
          }
          if (r != null && !rCompact) {
            nextSections.add(HomeFullCardSection(r));
          }
      }
    }

    final nextWeatherHidden = hasWeather ? false : weatherHidden;
    if (!hasWeather && !nextWeatherHidden) {
      nextSections.insert(0, const HomeWeatherSection());
      hasWeather = true;
    }

    final nextHidden = <HiddenHomeCard>[];
    for (final hidden in hiddenCards) {
      final entry = available[hidden.id];
      if (entry == null || !seenCards.add(hidden.id)) continue;
      nextHidden.add(
        hidden.copyWith(
          preferredSize: entry.$2.resolveSize(hidden.preferredSize),
        ),
      );
    }

    final missing =
        <(int index, String id, HomeCardContribution card)>[
          for (final entry in available.entries)
            if (!seenCards.contains(entry.key))
              (entry.value.$1, entry.key, entry.value.$2),
        ]..sort((a, b) {
          final order = a.$3.defaultOrder.compareTo(b.$3.defaultOrder);
          return order == 0 ? a.$1.compareTo(b.$1) : order;
        });

    final missingVisible = <(String id, HomeCardSize size)>[];
    for (final (_, id, card) in missing) {
      final resolved = card.resolveSize(card.defaultSize);
      if (card.defaultVisible) {
        missingVisible.add((id, resolved));
      } else {
        nextHidden.add(HiddenHomeCard(id: id, preferredSize: resolved));
      }
    }

    final packedMissing = _packCardsIntoSections(missingVisible);
    if (!hasGrid) {
      nextSections.addAll(packedMissing);
      nextSections.add(const HomeGridSection());
    } else if (packedMissing.isNotEmpty) {
      final gridIdx = nextSections.indexWhere((s) => s is HomeGridSection);
      nextSections.insertAll(gridIdx, packedMissing);
    }

    final availableGridSet = availableGridIds.toSet();
    final gridSeen = <String>{};
    final reconciledGridOrder = <String>[
      for (final id in gridOrder)
        if (availableGridSet.contains(id) && gridSeen.add(id)) id,
      for (final id in availableGridIds)
        if (gridSeen.add(id)) id,
    ];

    final reconciledHiddenGrid = Set<String>.unmodifiable(
      hiddenGridIds.intersection(availableGridSet),
    );
    final reconciledAutoHiddenGrid = Set<String>.unmodifiable(
      autoHiddenGridIds.intersection(reconciledHiddenGrid),
    );

    return HomeCardLayout(
      sections: List.unmodifiable(nextSections),
      hiddenCards: List.unmodifiable(nextHidden),
      weatherHidden: nextWeatherHidden,
      gridOrder: List.unmodifiable(reconciledGridOrder),
      hiddenGridIds: reconciledHiddenGrid,
      autoHiddenGridIds: reconciledAutoHiddenGrid,
    );
  }

  /// 纯函数：应用培养层次切换后的自动隐藏与自动恢复规则。
  ///
  /// - 切入不支持某模块的模式：若当前可见，则当作删除移入隐藏列表并标记为自动隐藏；
  ///   若此前已被用户手动删除，保持手动删除标记不变。
  /// - 切回支持某模块的模式：仅自动恢复此前标记为自动隐藏的项；用户手动删除的项不恢复。
  HomeCardLayout applyingAcademicTrack(
    Iterable<AppManifest> apps,
    AcademicTrack track,
  ) {
    final reconciled = reconcile(apps);
    final appById = {for (final app in apps) app.id: app};

    // 1. 首页宫格小程序自动隐藏 / 自动恢复。
    final nextHiddenGrid = {...reconciled.hiddenGridIds};
    final nextAutoHiddenGrid = {...reconciled.autoHiddenGridIds};
    for (final id in reconciled.gridOrder) {
      final app = appById[id];
      if (app == null) continue;
      if (!app.supportsTrack(track)) {
        if (!nextHiddenGrid.contains(id)) {
          nextHiddenGrid.add(id);
          nextAutoHiddenGrid.add(id);
        }
      } else if (nextAutoHiddenGrid.remove(id)) {
        nextHiddenGrid.remove(id);
      }
    }

    // 2. 首页卡片自动隐藏 / 自动恢复。
    final nextSections = [...reconciled.sections];
    final nextHiddenCards = [...reconciled.hiddenCards];

    for (final cardId in reconciled.visibleCardIds) {
      final app = appById[cardId];
      if (app == null || app.supportsTrack(track)) continue;
      final removedSize = _removeCardFromSections(nextSections, cardId);
      if (removedSize == null) continue;
      nextHiddenCards.removeWhere((item) => item.id == cardId);
      nextHiddenCards.add(
        HiddenHomeCard(
          id: cardId,
          preferredSize: removedSize,
          autoHidden: true,
        ),
      );
    }

    final cardsToRestore = <HiddenHomeCard>[
      for (final item in nextHiddenCards)
        if (item.autoHidden &&
            (appById[item.id]?.supportsTrack(track) ?? false))
          item,
    ];
    for (final item in cardsToRestore) {
      final contribution = appById[item.id]?.effectiveHomeCard;
      if (contribution == null) continue;
      nextHiddenCards.removeWhere((e) => e.id == item.id);
      final resolved = contribution.resolveSize(item.preferredSize);
      _insertCardAtDefaultPosition(
        sections: nextSections,
        apps: apps,
        cardId: item.id,
        resolvedSize: resolved,
      );
    }

    return reconciled.copyWith(
      sections: List.unmodifiable(nextSections),
      hiddenCards: List.unmodifiable(nextHiddenCards),
      hiddenGridIds: Set.unmodifiable(nextHiddenGrid),
      autoHiddenGridIds: Set.unmodifiable(nextAutoHiddenGrid),
    );
  }

  /// 纯函数：移动整个区块（天气、整行卡片、半宽行或小程序宫格大卡片）到目标索引。
  HomeCardLayout movingSection(
    Iterable<AppManifest> apps,
    int fromIndex,
    int toIndex,
  ) {
    final reconciled = reconcile(apps);
    final nextSections = [...reconciled.sections];
    if (fromIndex < 0 || fromIndex >= nextSections.length) return reconciled;
    final target = toIndex.clamp(0, nextSections.length - 1);
    if (fromIndex == target) return reconciled;
    final moved = nextSections.removeAt(fromIndex);
    nextSections.insert(target, moved);
    return reconciled.copyWith(sections: List.unmodifiable(nextSections));
  }

  /// 纯函数：将指定卡片放置到目标半宽行的左/右槽位。
  HomeCardLayout placingCardInHalfSlot(
    Iterable<AppManifest> apps,
    String cardId,
    int targetSectionIndex,
    HalfSlotSide targetSide,
  ) {
    final reconciled = reconcile(apps);
    final nextSections = [...reconciled.sections];
    if (targetSectionIndex < 0 || targetSectionIndex >= nextSections.length) {
      return reconciled;
    }
    final targetSection = nextSections[targetSectionIndex];
    if (targetSection is! HomeHalfRowSection) return reconciled;

    final contribution = _contributionOf(apps, cardId);
    if (contribution == null ||
        !contribution.supportedSizes.contains(HomeCardSize.compact)) {
      return reconciled;
    }

    final sourceSectionIndex = _findCardSectionIndex(nextSections, cardId);
    if (sourceSectionIndex < 0) return reconciled;
    final sourceSection = nextSections[sourceSectionIndex];
    final occupantId = targetSection.idAt(targetSide);
    if (occupantId == cardId) return reconciled;

    // 场景 1：同一半宽行内换位或互换。
    if (sourceSectionIndex == targetSectionIndex) {
      if (occupantId == null) {
        nextSections[targetSectionIndex] = targetSide == HalfSlotSide.left
            ? HomeHalfRowSection(leftId: cardId)
            : HomeHalfRowSection(rightId: cardId);
      } else {
        nextSections[targetSectionIndex] = HomeHalfRowSection(
          leftId: targetSection.rightId,
          rightId: targetSection.leftId,
        );
      }
      return reconciled.copyWith(sections: List.unmodifiable(nextSections));
    }

    // 场景 2：跨行且目标槽为空 → 从原行摘出并写入目标空槽。
    if (occupantId == null) {
      nextSections[targetSectionIndex] = targetSection.withSlot(
        targetSide,
        cardId,
      )!;
      switch (sourceSection) {
        case HomeFullCardSection():
          nextSections.removeAt(sourceSectionIndex);
        case HomeHalfRowSection():
          final remain = sourceSection.without(cardId);
          if (remain == null) {
            nextSections.removeAt(sourceSectionIndex);
          } else {
            nextSections[sourceSectionIndex] = remain;
          }
        case HomeWeatherSection():
        case HomeGridSection():
          return reconciled;
      }
      return reconciled.copyWith(sections: List.unmodifiable(nextSections));
    }

    // 场景 3：跨行且两张都是半宽卡 → 直接交换两个槽位，避免行高突变。
    if (sourceSection is HomeHalfRowSection) {
      final sourceSide = sourceSection.sideOf(cardId)!;
      nextSections[sourceSectionIndex] = sourceSection.withSlot(
        sourceSide,
        occupantId,
      )!;
      nextSections[targetSectionIndex] = targetSection.withSlot(
        targetSide,
        cardId,
      )!;
      return reconciled.copyWith(sections: List.unmodifiable(nextSections));
    }
    return reconciled;
  }

  /// 纯函数：将指定卡片移动到目标区块索引（支持将配对半宽行中的单张卡拆出独立成行）。
  HomeCardLayout movingCardToSectionIndex(
    Iterable<AppManifest> apps,
    String cardId,
    int targetSectionIndex,
  ) {
    final reconciled = reconcile(apps);
    final nextSections = [...reconciled.sections];
    final sourceIndex = _findCardSectionIndex(nextSections, cardId);
    if (sourceIndex < 0) return reconciled;

    final source = nextSections[sourceIndex];
    if (source is HomeFullCardSection ||
        (source is HomeHalfRowSection && !source.isPaired)) {
      return reconciled.movingSection(apps, sourceIndex, targetSectionIndex);
    }

    if (source is HomeHalfRowSection && source.isPaired) {
      final remain = source.without(cardId)!;
      nextSections[sourceIndex] = remain;
      final insertAt = targetSectionIndex.clamp(0, nextSections.length);
      nextSections.insert(insertAt, HomeHalfRowSection(leftId: cardId));
      return reconciled.copyWith(sections: List.unmodifiable(nextSections));
    }
    return reconciled;
  }

  /// 纯函数：按可见小程序列表的索引顺序重排宫格内小程序。
  HomeCardLayout reorderingGrid(
    Iterable<AppManifest> apps,
    String appId,
    int targetVisibleIndex,
  ) {
    final reconciled = reconcile(apps);
    final visible = [...reconciled.visibleGridIds];
    final oldIdx = visible.indexOf(appId);
    if (oldIdx < 0) return reconciled;
    final target = targetVisibleIndex.clamp(0, visible.length - 1);
    if (oldIdx == target) return reconciled;

    final moved = visible.removeAt(oldIdx);
    visible.insert(target, moved);

    // 保持隐藏小程序原有相对顺序，放在完整 gridOrder 中。
    final nextOrder = <String>[];
    var visibleCursor = 0;
    for (final id in reconciled.gridOrder) {
      if (reconciled.hiddenGridIds.contains(id)) {
        nextOrder.add(id);
      } else {
        nextOrder.add(visible[visibleCursor++]);
      }
    }
    return reconciled.copyWith(gridOrder: List.unmodifiable(nextOrder));
  }

  /// 按可见顺序提取全部小程序首页卡片 id。
  List<String> get visibleCardIds {
    final ids = <String>[];
    for (final section in sections) {
      switch (section) {
        case HomeFullCardSection(:final appId):
          ids.add(appId);
        case HomeHalfRowSection(:final leftId, :final rightId):
          if (leftId != null) ids.add(leftId);
          if (rightId != null) ids.add(rightId);
        case HomeWeatherSection():
        case HomeGridSection():
          break;
      }
    }
    return ids;
  }

  /// 查找指定可见卡片的当前尺寸；不在可见区块中返回 `null`。
  HomeCardSize? visibleSizeOf(String appId) {
    for (final section in sections) {
      switch (section) {
        case HomeFullCardSection(appId: final id) when id == appId:
          return HomeCardSize.full;
        case HomeHalfRowSection() when section.contains(appId):
          return HomeCardSize.compact;
        default:
          break;
      }
    }
    return null;
  }

  /// 按当前可见顺序返回宫格中显示的小程序 id。
  List<String> get visibleGridIds => [
    for (final id in gridOrder)
      if (!hiddenGridIds.contains(id)) id,
  ];

  Map<String, Object?> toJson() => {
    'version': currentVersion,
    'sections': [for (final section in sections) section.toJson()],
    'hiddenCards': [for (final item in hiddenCards) item.toJson()],
    'weatherHidden': weatherHidden,
    'gridOrder': gridOrder,
    'hiddenGridIds': hiddenGridIds.toList(),
    if (autoHiddenGridIds.isNotEmpty)
      'autoHiddenGridIds': autoHiddenGridIds.toList(),
  };

  /// 解析 JSON 字符串；内容损坏或格式不合法时安全返回空布局，交由 [reconcile]
  /// 回落到默认配置。
  static HomeCardLayout fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return fromJson(decoded);
    } catch (_) {
      return const HomeCardLayout();
    }
  }

  static HomeCardLayout fromJson(Object? decoded) {
    if (decoded is! Map) return const HomeCardLayout();

    final gridOrder = decoded['gridOrder'];
    final hiddenGridIds = decoded['hiddenGridIds'];
    final autoHiddenGridIds = decoded['autoHiddenGridIds'];
    final parsedGridOrder = gridOrder is List
        ? List<String>.unmodifiable(gridOrder.whereType<String>())
        : const <String>[];
    final parsedHiddenGrid = hiddenGridIds is List
        ? Set<String>.unmodifiable(hiddenGridIds.whereType<String>())
        : const <String>{};
    final parsedAutoHiddenGrid = autoHiddenGridIds is List
        ? Set<String>.unmodifiable(autoHiddenGridIds.whereType<String>())
        : const <String>{};
    final parsedWeatherHidden = decoded['weatherHidden'] == true;

    // Schema v3：显式 sections + hiddenCards。
    final rawSections = decoded['sections'];
    if (rawSections is List) {
      final sections = <HomeSection>[];
      for (final raw in rawSections) {
        final parsed = HomeSection.tryFromJson(raw);
        if (parsed != null) sections.add(parsed);
      }
      final rawHidden = decoded['hiddenCards'];
      final hidden = <HiddenHomeCard>[];
      final seenHidden = <String>{};
      if (rawHidden is List) {
        for (final raw in rawHidden) {
          final parsed = HiddenHomeCard.tryFromJson(raw);
          if (parsed != null && seenHidden.add(parsed.id)) {
            hidden.add(parsed);
          }
        }
      }
      return HomeCardLayout(
        sections: List.unmodifiable(sections),
        hiddenCards: List.unmodifiable(hidden),
        weatherHidden: parsedWeatherHidden,
        gridOrder: parsedGridOrder,
        hiddenGridIds: parsedHiddenGrid,
        autoHiddenGridIds: parsedAutoHiddenGrid,
      );
    }

    // 向下兼容 Schema v1 / v2（items + gridSectionIndex）。
    final rawItems = decoded['items'];
    if (rawItems is! List) return const HomeCardLayout();
    final visibleLegacy = <_LegacyItem>[];
    final hidden = <HiddenHomeCard>[];
    final seen = <String>{};
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final id = raw['id'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;
      final visible = raw['visible'] is bool ? raw['visible'] as bool : true;
      final sizeName = raw['size'];
      final size = HomeCardSize.values.firstWhere(
        (s) => s.name == sizeName,
        orElse: () => HomeCardSize.full,
      );
      final onRight = raw['onRight'] == true;
      if (visible) {
        visibleLegacy.add(_LegacyItem(id: id, size: size, onRight: onRight));
      } else {
        hidden.add(HiddenHomeCard(id: id, preferredSize: size));
      }
    }

    final rawGridIndex = decoded['gridSectionIndex'];
    final gridCardPos = rawGridIndex is int
        ? rawGridIndex.clamp(0, visibleLegacy.length)
        : visibleLegacy.length;

    final sections = <HomeSection>[const HomeWeatherSection()];
    var insertedGrid = false;
    var i = 0;
    while (i < visibleLegacy.length) {
      if (!insertedGrid && i >= gridCardPos) {
        sections.add(const HomeGridSection());
        insertedGrid = true;
      }
      final cur = visibleLegacy[i];
      // 若 gridCardPos 刚好落在两张 compact 中间，先拆开当前卡再插入宫格，避免吞并。
      final canPairNext =
          cur.size == HomeCardSize.compact &&
          i + 1 < visibleLegacy.length &&
          visibleLegacy[i + 1].size == HomeCardSize.compact &&
          (insertedGrid || i + 1 != gridCardPos);
      if (canPairNext) {
        sections.add(
          HomeHalfRowSection(leftId: cur.id, rightId: visibleLegacy[i + 1].id),
        );
        i += 2;
      } else if (cur.size == HomeCardSize.compact) {
        sections.add(
          cur.onRight
              ? HomeHalfRowSection(rightId: cur.id)
              : HomeHalfRowSection(leftId: cur.id),
        );
        i += 1;
      } else {
        sections.add(HomeFullCardSection(cur.id));
        i += 1;
      }
    }
    if (!insertedGrid) {
      sections.add(const HomeGridSection());
    }

    return HomeCardLayout(
      sections: List.unmodifiable(sections),
      hiddenCards: List.unmodifiable(hidden),
      weatherHidden: false,
      gridOrder: parsedGridOrder,
      hiddenGridIds: parsedHiddenGrid,
    );
  }

  HomeCardLayout copyWith({
    List<HomeSection>? sections,
    List<HiddenHomeCard>? hiddenCards,
    bool? weatherHidden,
    List<String>? gridOrder,
    Set<String>? hiddenGridIds,
    Set<String>? autoHiddenGridIds,
  }) => HomeCardLayout(
    sections: sections ?? this.sections,
    hiddenCards: hiddenCards ?? this.hiddenCards,
    weatherHidden: weatherHidden ?? this.weatherHidden,
    gridOrder: gridOrder ?? this.gridOrder,
    hiddenGridIds: hiddenGridIds ?? this.hiddenGridIds,
    autoHiddenGridIds: autoHiddenGridIds ?? this.autoHiddenGridIds,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeCardLayout &&
          listEquals(other.sections, sections) &&
          listEquals(other.hiddenCards, hiddenCards) &&
          other.weatherHidden == weatherHidden &&
          listEquals(other.gridOrder, gridOrder) &&
          setEquals(other.hiddenGridIds, hiddenGridIds) &&
          setEquals(other.autoHiddenGridIds, autoHiddenGridIds);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(sections),
    Object.hashAll(hiddenCards),
    weatherHidden,
    Object.hashAll(gridOrder),
    Object.hashAll(hiddenGridIds),
    Object.hashAll(autoHiddenGridIds),
  );
}

class _LegacyItem {
  const _LegacyItem({
    required this.id,
    required this.size,
    required this.onRight,
  });

  final String id;
  final HomeCardSize size;
  final bool onRight;
}

List<HomeSection> _packCardsIntoSections(
  List<(String id, HomeCardSize size)> cards,
) {
  final result = <HomeSection>[];
  var i = 0;
  while (i < cards.length) {
    final cur = cards[i];
    if (cur.$2 == HomeCardSize.compact &&
        i + 1 < cards.length &&
        cards[i + 1].$2 == HomeCardSize.compact) {
      result.add(HomeHalfRowSection(leftId: cur.$1, rightId: cards[i + 1].$1));
      i += 2;
    } else if (cur.$2 == HomeCardSize.compact) {
      result.add(HomeHalfRowSection(leftId: cur.$1));
      i += 1;
    } else {
      result.add(HomeFullCardSection(cur.$1));
      i += 1;
    }
  }
  return result;
}

HomeCardContribution? _contributionOf(Iterable<AppManifest> apps, String id) {
  for (final app in apps) {
    if (app.id == id) return app.effectiveHomeCard;
  }
  return null;
}

int _findCardSectionIndex(List<HomeSection> sections, String cardId) {
  for (var i = 0; i < sections.length; i++) {
    final section = sections[i];
    if (section is HomeFullCardSection && section.appId == cardId) return i;
    if (section is HomeHalfRowSection && section.contains(cardId)) return i;
  }
  return -1;
}

HomeCardSize? _removeCardFromSections(
  List<HomeSection> sections,
  String cardId,
) {
  final index = _findCardSectionIndex(sections, cardId);
  if (index < 0) return null;
  final current = sections[index];
  switch (current) {
    case HomeFullCardSection():
      sections.removeAt(index);
      return HomeCardSize.full;
    case HomeHalfRowSection():
      final remain = current.without(cardId);
      if (remain == null) {
        sections.removeAt(index);
      } else {
        sections[index] = remain;
      }
      return HomeCardSize.compact;
    case HomeWeatherSection():
    case HomeGridSection():
      return null;
  }
}

void _insertCardAtDefaultPosition({
  required List<HomeSection> sections,
  required Iterable<AppManifest> apps,
  required String cardId,
  required HomeCardSize resolvedSize,
}) {
  final defaultLayout = HomeCardLayout.defaultFor(apps);
  if (resolvedSize == HomeCardSize.compact) {
    final defaultRow = defaultLayout.sections
        .whereType<HomeHalfRowSection>()
        .where((row) => row.contains(cardId))
        .firstOrNull;
    if (defaultRow != null && defaultRow.isPaired) {
      final defaultSide = defaultRow.sideOf(cardId)!;
      final partnerId = defaultSide == HalfSlotSide.left
          ? defaultRow.rightId!
          : defaultRow.leftId!;
      final partnerIdx = _findCardSectionIndex(sections, partnerId);
      if (partnerIdx >= 0) {
        final partnerSection = sections[partnerIdx];
        if (partnerSection is HomeHalfRowSection &&
            partnerSection.hasEmptySlot) {
          if (partnerSection.idAt(defaultSide) == null) {
            sections[partnerIdx] = partnerSection.withSlot(
              defaultSide,
              cardId,
            )!;
          } else {
            sections[partnerIdx] = defaultSide == HalfSlotSide.left
                ? HomeHalfRowSection(leftId: cardId, rightId: partnerId)
                : HomeHalfRowSection(leftId: partnerId, rightId: cardId);
          }
          return;
        }
      }
    }
  }

  final defaultCardRank = <String, int>{};
  var rank = 1;
  for (final s in defaultLayout.sections) {
    switch (s) {
      case HomeFullCardSection(:final appId):
        defaultCardRank[appId] = rank++;
      case HomeHalfRowSection(:final leftId, :final rightId):
        if (leftId != null) defaultCardRank[leftId] = rank++;
        if (rightId != null) defaultCardRank[rightId] = rank++;
      case HomeWeatherSection():
      case HomeGridSection():
        break;
    }
  }
  for (final h in defaultLayout.hiddenCards) {
    defaultCardRank.putIfAbsent(h.id, () => rank++);
  }
  final gridRank = rank + 1;
  final targetRank = defaultCardRank[cardId] ?? rank;

  int sectionRank(HomeSection s) => switch (s) {
    HomeWeatherSection() => 0,
    HomeFullCardSection(:final appId) => defaultCardRank[appId] ?? rank,
    HomeHalfRowSection(:final leftId, :final rightId) => () {
      final l = leftId == null ? gridRank : (defaultCardRank[leftId] ?? rank);
      final r = rightId == null ? gridRank : (defaultCardRank[rightId] ?? rank);
      return l < r ? l : r;
    }(),
    HomeGridSection() => gridRank,
  };

  var insertAt = sections.length;
  for (var i = 0; i < sections.length; i++) {
    if (sectionRank(sections[i]) > targetRank) {
      insertAt = i;
      break;
    }
  }
  final newSection = resolvedSize == HomeCardSize.compact
      ? HomeHalfRowSection(leftId: cardId)
      : HomeFullCardSection(cardId);
  sections.insert(insertAt, newSection);
}

/// 首页布局持久化仓库：落盘到 `settings/home_card_layout.json`。
///
/// 所有读写异常都会静默降级为默认配置，参考 [AppThemeMode]。
class HomeCardLayoutStore extends ValueNotifier<HomeCardLayout> {
  HomeCardLayoutStore({
    Future<File?> Function()? fileProvider,
    HomeCardLayout initialLayout = const HomeCardLayout(),
  }) : _fileProvider = fileProvider ?? _defaultFile,
       super(initialLayout);

  static final instance = HomeCardLayoutStore();
  static final _log = AppLog.logger('core.home_card_layout');

  static const _fileName = 'home_card_layout.json';

  final Future<File?> Function() _fileProvider;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  static Future<File?> _defaultFile() async {
    try {
      final base = await AppDirectories.applicationSupport();
      return File(
        '${base.path}${Platform.pathSeparator}settings${Platform.pathSeparator}$_fileName',
      );
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  static Future<void> _write(File file, String content) async {
    try {
      await file.writeAsString(content);
    } on PathNotFoundException {
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    }
  }

  /// 冷启动读取一次本地布局；读不到或损坏时保持空布局（渲染时自动派生默认）。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _fileProvider();
    if (file == null) return;
    try {
      final raw = await file.readAsString();
      value = HomeCardLayout.fromJsonString(raw);
    } on PathNotFoundException {
      // 尚未落盘过配置，保持默认。
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
      value = const HomeCardLayout();
    }
  }

  /// 保存新布局：先更新内存通知界面，再串行异步落盘防止并发覆写。
  Future<void> save(HomeCardLayout layout) {
    if (layout == value) return _writeChain;
    value = layout;
    final payload = jsonEncode(layout.toJson());
    _writeChain = _writeChain.then((_) async {
      final file = await _fileProvider();
      if (file == null) return;
      try {
        await _write(file, payload);
      } catch (error, stackTrace) {
        _log.warning('save_failed', error: error, stackTrace: stackTrace);
      }
    });
    return _writeChain;
  }

  /// 移动整个区块（天气、整行卡片、半宽行或小程序宫格大卡片）到目标索引。
  Future<void> moveSection(
    Iterable<AppManifest> apps,
    int fromIndex,
    int toIndex,
  ) => save(value.movingSection(apps, fromIndex, toIndex));

  /// 将某张可见卡片移动到目标半宽行的指定槽位。
  Future<void> placeCardInHalfSlot(
    Iterable<AppManifest> apps,
    String cardId,
    int targetSectionIndex,
    HalfSlotSide targetSide,
  ) => save(
    value.placingCardInHalfSlot(apps, cardId, targetSectionIndex, targetSide),
  );

  /// 将某张可见卡片移动到目标区块索引（支持将配对行中的单张半宽卡拆出独立成行）。
  Future<void> moveCardToSectionIndex(
    Iterable<AppManifest> apps,
    String cardId,
    int targetSectionIndex,
  ) => save(value.movingCardToSectionIndex(apps, cardId, targetSectionIndex));

  /// 切换指定可见卡片的尺寸（50% ↔ 100%）。
  Future<void> toggleCardSize(Iterable<AppManifest> apps, String cardId) async {
    final reconciled = value.reconcile(apps);
    final current = reconciled.visibleSizeOf(cardId);
    if (current == null) return;
    await setCardSize(
      apps,
      cardId,
      current == HomeCardSize.compact
          ? HomeCardSize.full
          : HomeCardSize.compact,
    );
  }

  /// 设置指定可见卡片的尺寸（自动收敛到 [HomeCardContribution.supportedSizes]）。
  Future<void> setCardSize(
    Iterable<AppManifest> apps,
    String cardId,
    HomeCardSize requestedSize,
  ) async {
    final reconciled = value.reconcile(apps);
    final contribution = _contributionOf(apps, cardId);
    if (contribution == null) return;
    final targetSize = contribution.resolveSize(requestedSize);
    final sections = [...reconciled.sections];
    final index = _findCardSectionIndex(sections, cardId);
    if (index < 0) return;

    final current = sections[index];
    switch (current) {
      case HomeFullCardSection():
        if (targetSize == HomeCardSize.full) return;
        sections[index] = HomeHalfRowSection(leftId: cardId);
      case HomeHalfRowSection():
        if (targetSize == HomeCardSize.compact) return;
        final remain = current.without(cardId);
        if (remain == null) {
          sections[index] = HomeFullCardSection(cardId);
        } else {
          // 搭档留在原侧；原本在左侧放大的卡片插在上方，原本在右侧放大的插在下方。
          final wasLeft = current.leftId == cardId;
          sections[index] = remain;
          sections.insert(
            wasLeft ? index : index + 1,
            HomeFullCardSection(cardId),
          );
        }
      case HomeWeatherSection():
      case HomeGridSection():
        return;
    }

    await save(reconciled.copyWith(sections: List.unmodifiable(sections)));
  }

  /// 隐藏校园天气卡片。
  Future<void> hideWeather(Iterable<AppManifest> apps) async {
    final reconciled = value.reconcile(apps);
    if (reconciled.weatherHidden && !reconciled.hasWeatherSection) return;
    final sections = [
      for (final s in reconciled.sections)
        if (s is! HomeWeatherSection) s,
    ];
    await save(
      reconciled.copyWith(
        sections: List.unmodifiable(sections),
        weatherHidden: true,
      ),
    );
  }

  /// 将已隐藏的校园天气卡片恢复到默认位置（首页最顶部）。
  Future<void> restoreWeatherToDefault(Iterable<AppManifest> apps) async {
    final reconciled = value.reconcile(apps);
    if (reconciled.hasWeatherSection && !reconciled.weatherHidden) return;
    final sections = [
      const HomeWeatherSection(),
      for (final s in reconciled.sections)
        if (s is! HomeWeatherSection) s,
    ];
    await save(
      reconciled.copyWith(
        sections: List.unmodifiable(sections),
        weatherHidden: false,
      ),
    );
  }

  /// 隐藏指定首页卡片，并保留其当前尺寸偏好。
  Future<void> hideCard(Iterable<AppManifest> apps, String cardId) async {
    final reconciled = value.reconcile(apps);
    final sections = [...reconciled.sections];
    final index = _findCardSectionIndex(sections, cardId);
    if (index < 0) return;

    final current = sections[index];
    final HomeCardSize prevSize;
    switch (current) {
      case HomeFullCardSection():
        prevSize = HomeCardSize.full;
        sections.removeAt(index);
      case HomeHalfRowSection():
        prevSize = HomeCardSize.compact;
        final remain = current.without(cardId);
        if (remain == null) {
          sections.removeAt(index);
        } else {
          sections[index] = remain;
        }
      case HomeWeatherSection():
      case HomeGridSection():
        return;
    }

    final hidden = [
      for (final item in reconciled.hiddenCards)
        if (item.id != cardId) item,
      HiddenHomeCard(id: cardId, preferredSize: prevSize),
    ];

    await save(
      reconciled.copyWith(
        sections: List.unmodifiable(sections),
        hiddenCards: List.unmodifiable(hidden),
      ),
    );
  }

  /// 将已隐藏的卡片直接放入指定半宽行的空槽位（自动设为 50% 半宽）。
  Future<void> restoreCardToHalfSlot(
    Iterable<AppManifest> apps,
    String cardId,
    int sectionIndex,
    HalfSlotSide side,
  ) async {
    final reconciled = value.reconcile(apps);
    final contribution = _contributionOf(apps, cardId);
    if (contribution == null ||
        !contribution.supportedSizes.contains(HomeCardSize.compact)) {
      return;
    }
    if (!reconciled.hiddenCards.any((e) => e.id == cardId)) return;
    final sections = [...reconciled.sections];
    if (sectionIndex < 0 || sectionIndex >= sections.length) return;
    final target = sections[sectionIndex];
    if (target is! HomeHalfRowSection || target.idAt(side) != null) return;

    sections[sectionIndex] = target.withSlot(side, cardId)!;
    final hidden = [
      for (final item in reconciled.hiddenCards)
        if (item.id != cardId) item,
    ];
    await save(
      reconciled.copyWith(
        sections: List.unmodifiable(sections),
        hiddenCards: List.unmodifiable(hidden),
      ),
    );
  }

  /// 恢复已隐藏卡片：
  /// - 传入 [sectionIndex] 时插入到该指定索引；
  /// - 省略 [sectionIndex] 时（右下角 `+` / 底部占位）自动回到其默认位置，
  ///   若为半宽卡且默认搭档正独占半宽行空槽，则直接归位并排。
  Future<void> restoreCardAt(
    Iterable<AppManifest> apps,
    String cardId, {
    int? sectionIndex,
    HomeCardSize? forceSize,
  }) async {
    final reconciled = value.reconcile(apps);
    final contribution = _contributionOf(apps, cardId);
    if (contribution == null) return;
    final hiddenItem = reconciled.hiddenCards
        .where((e) => e.id == cardId)
        .firstOrNull;
    if (hiddenItem == null) return;

    final resolved = contribution.resolveSize(
      forceSize ?? hiddenItem.preferredSize,
    );
    final sections = [...reconciled.sections];
    final hidden = [
      for (final item in reconciled.hiddenCards)
        if (item.id != cardId) item,
    ];

    if (sectionIndex != null) {
      final newSection = resolved == HomeCardSize.compact
          ? HomeHalfRowSection(leftId: cardId)
          : HomeFullCardSection(cardId);
      final insertAt = sectionIndex.clamp(0, sections.length);
      sections.insert(insertAt, newSection);
      await save(
        reconciled.copyWith(
          sections: List.unmodifiable(sections),
          hiddenCards: List.unmodifiable(hidden),
        ),
      );
      return;
    }

    // 回到默认位置：根据默认布局计算卡片相对顺序及默认半宽搭档。
    _insertCardAtDefaultPosition(
      sections: sections,
      apps: apps,
      cardId: cardId,
      resolvedSize: resolved,
    );
    await save(
      reconciled.copyWith(
        sections: List.unmodifiable(sections),
        hiddenCards: List.unmodifiable(hidden),
      ),
    );
  }

  /// 按可见小程序列表的索引顺序拖动重排宫格内小程序。
  Future<void> reorderGrid(
    Iterable<AppManifest> apps,
    String appId,
    int targetVisibleIndex,
  ) => save(value.reorderingGrid(apps, appId, targetVisibleIndex));

  /// 从首页宫格隐藏或恢复单个小程序（视为用户手动操作，清除自动隐藏标记）。
  Future<void> setGridVisible(
    Iterable<AppManifest> apps,
    String appId,
    bool visible,
  ) async {
    final reconciled = value.reconcile(apps);
    if (!reconciled.gridOrder.contains(appId)) return;
    final hidden = {...reconciled.hiddenGridIds};
    final autoHidden = {...reconciled.autoHiddenGridIds};
    if (visible) {
      final removed = hidden.remove(appId);
      final removedAuto = autoHidden.remove(appId);
      if (!removed && !removedAuto) return;
    } else {
      final added = hidden.add(appId);
      final removedAuto = autoHidden.remove(appId);
      if (!added && !removedAuto) return;
    }
    await save(
      reconciled.copyWith(
        hiddenGridIds: Set.unmodifiable(hidden),
        autoHiddenGridIds: Set.unmodifiable(autoHidden),
      ),
    );
  }

  /// 按当前培养层次应用自动隐藏与自动恢复规则并落盘。
  Future<void> applyAcademicTrack(
    Iterable<AppManifest> apps,
    AcademicTrack track,
  ) async {
    await load();
    await save(value.applyingAcademicTrack(apps, track));
  }

  /// 恢复默认布局并落盘。
  Future<void> resetToDefault(
    Iterable<AppManifest> apps, {
    AcademicTrack track = AcademicTrack.undergraduate,
  }) => save(HomeCardLayout.defaultFor(apps, track: track));

  /// 仅测试用：重置内存状态与加载门控。
  @visibleForTesting
  void resetForTest({HomeCardLayout layout = const HomeCardLayout()}) {
    _loading = null;
    _writeChain = Future<void>.value();
    value = layout;
  }
}
