import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

/// How each detached/mapped remote display window should occupy its target local screen.
enum MultiScreenFillMode {
  /// Fill the target monitor's visible work area (or full frame) without entering
  /// macOS native Space fullscreen. Avoids macOS Spaces black-screen conflicts across
  /// multiple monitors and keeps seamless cross-screen cursor movement (UU-style).
  borderlessFill,

  /// Enter OS native fullscreen on the target monitor.
  nativeFullscreen,

  /// Place windows as tiled normal windows (ideal when local monitors < remote displays).
  windowedTile,
}

MultiScreenFillMode multiScreenFillModeFromString(String? value) {
  switch (value) {
    case 'nativeFullscreen':
      return MultiScreenFillMode.nativeFullscreen;
    case 'windowedTile':
      return MultiScreenFillMode.windowedTile;
    case 'borderlessFill':
    default:
      return MultiScreenFillMode.borderlessFill;
  }
}

/// Describes a local physical monitor on the controlling device.
class LocalMonitorInfo {
  final int index;
  final String name;
  final Rect frame;
  final Rect visibleFrame;
  final double scaleFactor;
  final bool isPrimary;

  const LocalMonitorInfo({
    required this.index,
    required this.name,
    required this.frame,
    required this.visibleFrame,
    this.scaleFactor = 1.0,
    this.isPrimary = false,
  });

  /// Effective rect used for borderless filling (prefers visibleFrame when valid).
  Rect get fillRect =>
      (visibleFrame.width > 100 && visibleFrame.height > 100)
          ? visibleFrame
          : frame;

  String get resolutionLabel =>
      '${frame.width.round()}×${frame.height.round()}';

  Map<String, dynamic> toJson() => {
        'index': index,
        'name': name,
        'frame': _rectToJson(frame),
        'visibleFrame': _rectToJson(visibleFrame),
        'scaleFactor': scaleFactor,
        'isPrimary': isPrimary,
      };

  static LocalMonitorInfo fromJson(Map<String, dynamic> json,
      {int fallbackIndex = 0}) {
    final frame = _rectFromJson(json['frame']);
    final visible = json['visibleFrame'] != null
        ? _rectFromJson(json['visibleFrame'])
        : frame;
    return LocalMonitorInfo(
      index: (json['index'] as num?)?.toInt() ?? fallbackIndex,
      name: (json['name'] as String?) ?? 'Monitor ${fallbackIndex + 1}',
      frame: frame,
      visibleFrame: visible,
      scaleFactor: (json['scaleFactor'] as num?)?.toDouble() ?? 1.0,
      isPrimary: json['isPrimary'] == true,
    );
  }
}

/// Describes a remote display reported by the controlled peer.
class RemoteMonitorInfo {
  final int index;
  final double x;
  final double y;
  final int width;
  final int height;
  final double scale;
  final bool isPrimary;

  const RemoteMonitorInfo({
    required this.index,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.scale = 1.0,
    this.isPrimary = false,
  });

  String get resolutionLabel => '$width×$height';
}

/// A single window placement assignment produced by [MultiScreenPlanner].
class DisplayWindowAssignment {
  final int remoteDisplayIndex;
  final int localMonitorIndex;
  final Rect targetRect;
  final MultiScreenFillMode fillMode;
  final bool reuseCurrentWindow;

  const DisplayWindowAssignment({
    required this.remoteDisplayIndex,
    required this.localMonitorIndex,
    required this.targetRect,
    required this.fillMode,
    required this.reuseCurrentWindow,
  });

  Map<String, dynamic> toJson() => {
        'remote_display': remoteDisplayIndex,
        'local_monitor': localMonitorIndex,
        'screen_rect': _rectToJson(targetRect),
        'fill_mode': fillMode.name,
        'reuse_current': reuseCurrentWindow,
      };

  static DisplayWindowAssignment fromJson(Map<String, dynamic> json) {
    return DisplayWindowAssignment(
      remoteDisplayIndex: (json['remote_display'] as num).toInt(),
      localMonitorIndex: (json['local_monitor'] as num).toInt(),
      targetRect: _rectFromJson(json['screen_rect']),
      fillMode: multiScreenFillModeFromString(json['fill_mode'] as String?),
      reuseCurrentWindow: json['reuse_current'] == true,
    );
  }
}

/// Persisted per-peer multi-screen layout preferences.
class PeerMultiScreenPrefs {
  final MultiScreenFillMode fillMode;
  final bool autoSpreadOnConnect;

  /// Map of topology signature -> { remoteDisplayIndex: localMonitorIndex }.
  final Map<String, Map<int, int>> mappingsByTopology;

  const PeerMultiScreenPrefs({
    this.fillMode = MultiScreenFillMode.borderlessFill,
    this.autoSpreadOnConnect = false,
    this.mappingsByTopology = const {},
  });

  Map<int, int> mappingFor(String topologySig) =>
      Map<int, int>.from(mappingsByTopology[topologySig] ?? const {});

  PeerMultiScreenPrefs copyWith({
    MultiScreenFillMode? fillMode,
    bool? autoSpreadOnConnect,
    Map<String, Map<int, int>>? mappingsByTopology,
  }) {
    return PeerMultiScreenPrefs(
      fillMode: fillMode ?? this.fillMode,
      autoSpreadOnConnect: autoSpreadOnConnect ?? this.autoSpreadOnConnect,
      mappingsByTopology: mappingsByTopology ?? this.mappingsByTopology,
    );
  }

  Map<String, dynamic> toJson() => {
        'fillMode': fillMode.name,
        'autoSpreadOnConnect': autoSpreadOnConnect,
        'mappings': mappingsByTopology.map(
          (sig, mapping) => MapEntry(
            sig,
            mapping.map((k, v) => MapEntry(k.toString(), v)),
          ),
        ),
      };

  static PeerMultiScreenPrefs fromJson(Map<String, dynamic> json) {
    final rawMappings = json['mappings'] as Map<String, dynamic>? ?? const {};
    final parsed = <String, Map<int, int>>{};
    for (final entry in rawMappings.entries) {
      final inner = entry.value;
      if (inner is Map<String, dynamic>) {
        final m = <int, int>{};
        for (final kv in inner.entries) {
          final rIdx = int.tryParse(kv.key);
          final lIdx = (kv.value as num?)?.toInt();
          if (rIdx != null && lIdx != null) {
            m[rIdx] = lIdx;
          }
        }
        parsed[entry.key] = m;
      }
    }
    return PeerMultiScreenPrefs(
      fillMode: multiScreenFillModeFromString(json['fillMode'] as String?),
      autoSpreadOnConnect: json['autoSpreadOnConnect'] == true,
      mappingsByTopology: parsed,
    );
  }

  String encode() => jsonEncode(toJson());

  static PeerMultiScreenPrefs decode(String raw) {
    if (raw.trim().isEmpty) return const PeerMultiScreenPrefs();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return fromJson(map);
      }
    } catch (_) {}
    return const PeerMultiScreenPrefs();
  }
}

/// Pure spatial planner for UU-Remote-style multi-screen mapping & window tiling.
class MultiScreenPlanner {
  const MultiScreenPlanner._();

  /// Deterministic topology signature so saved monitor mappings automatically adapt
  /// when plugging/unplugging external displays.
  static String topologySignature(List<LocalMonitorInfo> localMonitors) {
    final sorted = sortLocalMonitors(localMonitors);
    final parts = sorted.map((m) =>
        '${m.frame.left.round()},${m.frame.top.round()},${m.frame.width.round()}x${m.frame.height.round()}');
    return '${sorted.length}:${parts.join('|')}';
  }

  /// Sort local monitors spatially: left-to-right, then top-to-bottom.
  static List<LocalMonitorInfo> sortLocalMonitors(
      List<LocalMonitorInfo> monitors) {
    final copy = List<LocalMonitorInfo>.from(monitors);
    copy.sort((a, b) {
      final dx = a.frame.left.compareTo(b.frame.left);
      if (dx != 0) return dx;
      final dy = a.frame.top.compareTo(b.frame.top);
      if (dy != 0) return dy;
      return a.index.compareTo(b.index);
    });
    return copy;
  }

  /// Sort remote displays spatially: left-to-right, then top-to-bottom.
  static List<RemoteMonitorInfo> sortRemoteMonitors(
      List<RemoteMonitorInfo> monitors) {
    final copy = List<RemoteMonitorInfo>.from(monitors);
    copy.sort((a, b) {
      final dx = a.x.compareTo(b.x);
      if (dx != 0) return dx;
      final dy = a.y.compareTo(b.y);
      if (dy != 0) return dy;
      return a.index.compareTo(b.index);
    });
    return copy;
  }

  /// Build a multi-screen spread plan ("Multi-Screen to Multi-Screen").
  ///
  /// - When multiple local monitors exist: maps remote displays 1-to-1 onto local
  ///   physical monitors in spatial order (honoring [customMapping] overrides).
  /// - When only 1 local monitor exists (or [fillMode] == [MultiScreenFillMode.windowedTile]):
  ///   computes non-overlapping tiled rectangles on the active local monitor.
  static List<DisplayWindowAssignment> buildSpreadPlan({
    required List<LocalMonitorInfo> localMonitors,
    required List<RemoteMonitorInfo> remoteDisplays,
    required int currentRemoteDisplay,
    int? currentLocalMonitorIndex,
    MultiScreenFillMode fillMode = MultiScreenFillMode.borderlessFill,
    Map<int, int> customMapping = const {},
    bool includeOverflowAsTiled = false,
  }) {
    if (localMonitors.isEmpty || remoteDisplays.isEmpty) {
      return const [];
    }

    if (localMonitors.length == 1 ||
        fillMode == MultiScreenFillMode.windowedTile) {
      final targetLocal = _findLocalByIndex(
            localMonitors,
            currentLocalMonitorIndex,
          ) ??
          localMonitors.first;
      return buildTileAllPlan(
        targetMonitor: targetLocal,
        remoteDisplays: remoteDisplays,
        currentRemoteDisplay: currentRemoteDisplay,
      );
    }

    final sortedLocal = sortLocalMonitors(localMonitors);
    final sortedRemote = sortRemoteMonitors(remoteDisplays);
    final localByIdx = {for (final m in localMonitors) m.index: m};
    final remoteByIdx = {for (final r in remoteDisplays) r.index: r};

    final usedLocal = <int>{};
    final assignedRemote = <int>{};
    final rawPairs = <MapEntry<int, int>>[];

    // 1. Apply valid user custom overrides first.
    for (final entry in customMapping.entries) {
      if (remoteByIdx.containsKey(entry.key) &&
          localByIdx.containsKey(entry.value) &&
          !usedLocal.contains(entry.value) &&
          !assignedRemote.contains(entry.key)) {
        rawPairs.add(MapEntry(entry.key, entry.value));
        assignedRemote.add(entry.key);
        usedLocal.add(entry.value);
      }
    }

    // 2. Pair remaining remote displays to remaining local monitors in spatial order.
    final remainingRemote = sortedRemote
        .where((r) => !assignedRemote.contains(r.index))
        .toList();
    final remainingLocal =
        sortedLocal.where((l) => !usedLocal.contains(l.index)).toList();

    final pairCount = math.min(remainingRemote.length, remainingLocal.length);
    for (int i = 0; i < pairCount; i++) {
      final rIdx = remainingRemote[i].index;
      final lIdx = remainingLocal[i].index;
      rawPairs.add(MapEntry(rIdx, lIdx));
      assignedRemote.add(rIdx);
      usedLocal.add(lIdx);
    }

    if (rawPairs.isEmpty) return const [];

    // Decide which assignment reuses the current window to minimize flicker:
    // Prefer the one already showing currentRemoteDisplay, else the one targeting
    // currentLocalMonitorIndex, else the first entry.
    int reuseIndex = rawPairs.indexWhere((e) => e.key == currentRemoteDisplay);
    if (reuseIndex < 0 && currentLocalMonitorIndex != null) {
      reuseIndex =
          rawPairs.indexWhere((e) => e.value == currentLocalMonitorIndex);
    }
    if (reuseIndex < 0) reuseIndex = 0;

    final assignments = <DisplayWindowAssignment>[];
    for (int i = 0; i < rawPairs.length; i++) {
      final rIdx = rawPairs[i].key;
      final lIdx = rawPairs[i].value;
      final monitor = localByIdx[lIdx]!;
      final rect = fillMode == MultiScreenFillMode.nativeFullscreen
          ? monitor.frame
          : monitor.fillRect;
      assignments.add(DisplayWindowAssignment(
        remoteDisplayIndex: rIdx,
        localMonitorIndex: lIdx,
        targetRect: rect,
        fillMode: fillMode,
        reuseCurrentWindow: i == reuseIndex,
      ));
    }

    // 3. Optional overflow handling when remote has more displays than local monitors.
    if (includeOverflowAsTiled && assignedRemote.length < remoteDisplays.length) {
      final overflow = sortedRemote
          .where((r) => !assignedRemote.contains(r.index))
          .toList();
      final primaryLocal = localMonitors.firstWhere(
        (m) => m.isPrimary,
        orElse: () => sortedLocal.first,
      );
      final rects = computeTileRects(primaryLocal.fillRect, overflow.length);
      for (int i = 0; i < overflow.length; i++) {
        assignments.add(DisplayWindowAssignment(
          remoteDisplayIndex: overflow[i].index,
          localMonitorIndex: primaryLocal.index,
          targetRect: rects[i],
          fillMode: MultiScreenFillMode.windowedTile,
          reuseCurrentWindow: false,
        ));
      }
    }

    return assignments;
  }

  /// Tile all remote displays onto a single local monitor without overlapping.
  static List<DisplayWindowAssignment> buildTileAllPlan({
    required LocalMonitorInfo targetMonitor,
    required List<RemoteMonitorInfo> remoteDisplays,
    required int currentRemoteDisplay,
    double gap = 8.0,
  }) {
    if (remoteDisplays.isEmpty) return const [];
    final sortedRemote = sortRemoteMonitors(remoteDisplays);
    final rects =
        computeTileRects(targetMonitor.fillRect, sortedRemote.length, gap: gap);
    int reuseIdx =
        sortedRemote.indexWhere((r) => r.index == currentRemoteDisplay);
    if (reuseIdx < 0) reuseIdx = 0;

    return List.generate(sortedRemote.length, (i) {
      return DisplayWindowAssignment(
        remoteDisplayIndex: sortedRemote[i].index,
        localMonitorIndex: targetMonitor.index,
        targetRect: rects[i],
        fillMode: MultiScreenFillMode.windowedTile,
        reuseCurrentWindow: i == reuseIdx,
      );
    });
  }

  /// Compute balanced grid tile rects within [area] for [count] windows.
  /// - 1: full area
  /// - 2: side-by-side 50% / 50%
  /// - 3: primary left 55% + two stacked right 45% (ergonomic for 1 main + 2 side screens)
  /// - 4+: balanced rows x cols grid
  static List<Rect> computeTileRects(Rect area, int count, {double gap = 8.0}) {
    if (count <= 0) return const [];
    if (count == 1) return [area];

    if (count == 2) {
      final w = (area.width - gap) / 2.0;
      return [
        Rect.fromLTWH(area.left, area.top, w, area.height),
        Rect.fromLTWH(area.left + w + gap, area.top, w, area.height),
      ];
    }

    if (count == 3) {
      final leftW = (area.width - gap) * 0.55;
      final rightW = area.width - gap - leftW;
      final halfH = (area.height - gap) / 2.0;
      return [
        Rect.fromLTWH(area.left, area.top, leftW, area.height),
        Rect.fromLTWH(area.left + leftW + gap, area.top, rightW, halfH),
        Rect.fromLTWH(
            area.left + leftW + gap, area.top + halfH + gap, rightW, halfH),
      ];
    }

    final cols = math.sqrt(count).ceil();
    final rows = (count / cols).ceil();
    final cellW = (area.width - gap * (cols - 1)) / cols;
    final cellH = (area.height - gap * (rows - 1)) / rows;
    final rects = <Rect>[];
    for (int i = 0; i < count; i++) {
      final r = i ~/ cols;
      final c = i % cols;
      rects.add(Rect.fromLTWH(
        area.left + c * (cellW + gap),
        area.top + r * (cellH + gap),
        cellW,
        cellH,
      ));
    }
    return rects;
  }

  /// Pick the best local monitor when detaching a single remote display into a new window.
  /// Prioritizes:
  /// 1. Explicit [preferredLocalIndex] if provided and valid;
  /// 2. An unoccupied secondary monitor (not in [occupiedLocalIndices] and != [currentLocalIndex]);
  /// 3. Any unoccupied monitor;
  /// 4. Next monitor in spatial order (round-robin).
  static LocalMonitorInfo? pickBestMonitorForDetach({
    required List<LocalMonitorInfo> localMonitors,
    required int remoteDisplayIndex,
    int? currentLocalIndex,
    Set<int> occupiedLocalIndices = const {},
    int? preferredLocalIndex,
  }) {
    if (localMonitors.isEmpty) return null;
    final sorted = sortLocalMonitors(localMonitors);

    if (preferredLocalIndex != null) {
      final explicit = _findLocalByIndex(sorted, preferredLocalIndex);
      if (explicit != null) return explicit;
    }

    final freeOther = sorted.where((m) =>
        !occupiedLocalIndices.contains(m.index) &&
        m.index != currentLocalIndex);
    if (freeOther.isNotEmpty) return freeOther.first;

    final freeAny =
        sorted.where((m) => !occupiedLocalIndices.contains(m.index));
    if (freeAny.isNotEmpty) return freeAny.first;

    final other = sorted.where((m) => m.index != currentLocalIndex).toList();
    if (other.isNotEmpty) {
      return other[remoteDisplayIndex % other.length];
    }
    return sorted[remoteDisplayIndex % sorted.length];
  }

  /// Determine which local monitor contains the center of [windowFrame].
  static LocalMonitorInfo? findMonitorForWindow(
    List<LocalMonitorInfo> localMonitors,
    Rect windowFrame,
  ) {
    if (localMonitors.isEmpty) return null;
    final center = windowFrame.center;
    for (final m in localMonitors) {
      if (m.frame.contains(center)) return m;
    }
    // Fallback: monitor with largest intersection area.
    LocalMonitorInfo best = localMonitors.first;
    double bestArea = -1;
    for (final m in localMonitors) {
      final inter = m.frame.intersect(windowFrame);
      final area = (inter.width > 0 && inter.height > 0)
          ? inter.width * inter.height
          : 0.0;
      if (area > bestArea) {
        bestArea = area;
        best = m;
      }
    }
    return best;
  }

  static LocalMonitorInfo? _findLocalByIndex(
      List<LocalMonitorInfo> list, int? idx) {
    if (idx == null) return null;
    for (final m in list) {
      if (m.index == idx) return m;
    }
    return null;
  }
}

Map<String, double> _rectToJson(Rect rect) => {
      'l': rect.left,
      't': rect.top,
      'r': rect.right,
      'b': rect.bottom,
    };

Rect _rectFromJson(dynamic raw) {
  final map = raw as Map<String, dynamic>;
  return Rect.fromLTRB(
    (map['l'] as num).toDouble(),
    (map['t'] as num).toDouble(),
    (map['r'] as num).toDouble(),
    (map['b'] as num).toDouble(),
  );
}
