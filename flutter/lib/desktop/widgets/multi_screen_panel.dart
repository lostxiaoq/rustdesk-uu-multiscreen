import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/multi_screen_coordinator.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';

/// UU-Remote-inspired multi-screen control panel embedded inside the desktop
/// remote toolbar monitor menu.
class UuMultiScreenPanel extends StatefulWidget {
  final String peerId;
  final FFI ffi;
  final VoidCallback onDismissMenu;

  const UuMultiScreenPanel({
    Key? key,
    required this.peerId,
    required this.ffi,
    required this.onDismissMenu,
  }) : super(key: key);

  @override
  State<UuMultiScreenPanel> createState() => _UuMultiScreenPanelState();
}

class _UuMultiScreenPanelState extends State<UuMultiScreenPanel> {
  List<LocalMonitorInfo> _localMonitors = const [];
  Map<int, int> _openDisplayWindows = const {};
  PeerMultiScreenPrefs _prefs = const PeerMultiScreenPrefs();
  int? _currentLocalMonitorIndex;
  bool _loading = true;
  bool _busy = false;

  bool get _isZh {
    try {
      final lang = bind.mainGetLocalOption(key: kCommConfKeyLang).toLowerCase();
      if (lang.startsWith('zh') || lang == 'cn' || lang == 'tw') return true;
      if (lang.isNotEmpty) return false;
    } catch (_) {}
    final sysLang = WidgetsBinding.instance.platformDispatcher.locale.languageCode
        .toLowerCase();
    return sysLang.startsWith('zh');
  }

  String _tr(String zh, String en) => _isZh ? zh : en;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final monitors = await getLocalMonitorInfos();
    final openMap = await queryPeerDisplayWindows(widget.peerId);
    final prefs = loadPeerMultiScreenPrefs(widget.peerId);

    int? curLocalIdx;
    try {
      final curFrame =
          await WindowController.fromWindowId(stateGlobal.windowId).getFrame();
      curLocalIdx =
          MultiScreenPlanner.findMonitorForWindow(monitors, curFrame)?.index;
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _localMonitors = monitors;
      _openDisplayWindows = openMap;
      _prefs = prefs;
      _currentLocalMonitorIndex = curLocalIdx;
      _loading = false;
    });
  }

  List<RemoteMonitorInfo> _buildRemoteInfos() {
    final pi = widget.ffi.ffiModel.pi;
    return List.generate(pi.displays.length, (i) {
      final d = pi.displays[i];
      return RemoteMonitorInfo(
        index: i,
        x: d.x,
        y: d.y,
        width: d.width,
        height: d.height,
        scale: d.scale,
        isPrimary: i == pi.primaryDisplay || (pi.primaryDisplay < 0 && i == 0),
      );
    });
  }

  String get _topologySig =>
      MultiScreenPlanner.topologySignature(_localMonitors);

  Future<void> _updatePrefs(PeerMultiScreenPrefs next) async {
    setState(() => _prefs = next);
    await savePeerMultiScreenPrefs(widget.peerId, next);
  }

  Future<void> _onSpreadAll() async {
    if (_busy || _localMonitors.isEmpty) return;
    setState(() => _busy = true);
    try {
      final pi = widget.ffi.ffiModel.pi;
      final remoteInfos = _buildRemoteInfos();
      final plan = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: _localMonitors,
        remoteDisplays: remoteInfos,
        currentRemoteDisplay: pi.currentDisplay,
        currentLocalMonitorIndex: _currentLocalMonitorIndex,
        fillMode: _prefs.fillMode,
        customMapping: _prefs.mappingFor(_topologySig),
      );
      widget.onDismissMenu();
      await applyMultiScreenPlan(widget.peerId, pi.displays.length, plan);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onTileAll() async {
    if (_busy || _localMonitors.isEmpty) return;
    setState(() => _busy = true);
    try {
      final pi = widget.ffi.ffiModel.pi;
      final remoteInfos = _buildRemoteInfos();
      final targetLocal = _localMonitors.firstWhere(
        (m) => m.index == _currentLocalMonitorIndex,
        orElse: () => _localMonitors.first,
      );
      final plan = MultiScreenPlanner.buildTileAllPlan(
        targetMonitor: targetLocal,
        remoteDisplays: remoteInfos,
        currentRemoteDisplay: pi.currentDisplay,
      );
      widget.onDismissMenu();
      await applyMultiScreenPlan(widget.peerId, pi.displays.length, plan);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onMergeAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      widget.onDismissMenu();
      await closeOtherDisplayWindows(widget.peerId);
      if (isMacOS) {
        await RdPlatformChannel.instance.restoreFromBorderlessFill();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onDetachDisplay(int remoteIdx, {int? targetLocalIdx}) async {
    final pi = widget.ffi.ffiModel.pi;
    final mapping = _prefs.mappingFor(_topologySig);
    final preferredLocal = targetLocalIdx ?? mapping[remoteIdx];

    final occupied = <int>{};
    if (_currentLocalMonitorIndex != null) {
      occupied.add(_currentLocalMonitorIndex!);
    }
    for (final entry in _openDisplayWindows.entries) {
      if (entry.key == remoteIdx) continue;
      try {
        final f = await WindowController.fromWindowId(entry.value).getFrame();
        final m = MultiScreenPlanner.findMonitorForWindow(_localMonitors, f);
        if (m != null) occupied.add(m.index);
      } catch (_) {}
    }

    final bestLocal = MultiScreenPlanner.pickBestMonitorForDetach(
      localMonitors: _localMonitors,
      remoteDisplayIndex: remoteIdx,
      currentLocalIndex: _currentLocalMonitorIndex,
      occupiedLocalIndices: occupied,
      preferredLocalIndex: preferredLocal,
    );

    final rect = bestLocal == null
        ? null
        : (_prefs.fillMode == MultiScreenFillMode.nativeFullscreen
            ? bestLocal.frame
            : bestLocal.fillRect);

    widget.onDismissMenu();
    openMonitorInNewTabOrWindow(
      remoteIdx,
      widget.peerId,
      pi,
      screenRect: rect,
      fillMode: _prefs.fillMode,
    );
  }

  Future<void> _onSelectMapping(int remoteIdx, int? localIdx) async {
    final sig = _topologySig;
    final nextMap = Map<String, Map<int, int>>.from(
      _prefs.mappingsByTopology.map((k, v) => MapEntry(k, Map<int, int>.from(v))),
    );
    final current = nextMap[sig] ?? <int, int>{};
    if (localIdx == null) {
      current.remove(remoteIdx);
    } else {
      // Ensure 1-to-1 mapping by clearing any previous remote display bound to localIdx.
      current.removeWhere((k, v) => v == localIdx && k != remoteIdx);
      current[remoteIdx] = localIdx;
    }
    nextMap[sig] = current;
    await _updatePrefs(_prefs.copyWith(mappingsByTopology: nextMap));
  }

  @override
  Widget build(BuildContext context) {
    final pi = widget.ffi.ffiModel.pi;
    final remoteInfos = _buildRemoteInfos();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? Colors.white12 : Colors.black12;
    final cardBg = isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.03);
    final accent = MyTheme.accent;

    return Container(
      width: 340,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header summary
          Row(
            children: [
              Icon(Icons.monitor_rounded, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(
                _tr('多屏协同', 'Multi-Screen Sync'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.textTheme.bodyMedium?.color,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _loading
                      ? '...'
                      : _tr(
                          '远端 ${remoteInfos.length} 屏 ↔ 本地 ${_localMonitors.length} 屏',
                          '${remoteInfos.length} Remote ↔ ${_localMonitors.length} Local',
                        ),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Primary one-click actions (UU-style)
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: (_loading || _busy) ? null : _onSpreadAll,
                  icon: const Icon(Icons.view_carousel_rounded, size: 15),
                  label: Text(
                    _localMonitors.length > 1
                        ? _tr('一键多屏铺满', 'Spread Across Monitors')
                        : _tr('一键多窗平铺', 'Tile All Screens'),
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: const Size(0, 32),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: _tr('在当前屏网格平铺所有远端屏幕', 'Tile all remote screens on current monitor'),
                child: OutlinedButton(
                  onPressed: (_loading || _busy) ? null : _onTileAll,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Icon(Icons.grid_view_rounded, size: 15),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: _tr('收回全部副屏窗口', 'Close all other display windows'),
                child: OutlinedButton(
                  onPressed: (_loading || _busy) ? null : _onMergeAll,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Icon(Icons.close_fullscreen_rounded, size: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Remote display cards with detach + local monitor target selector
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: remoteInfos.map((remote) {
                  final isCurrent = pi.currentDisplay == remote.index;
                  final isDetachedElsewhere =
                      _openDisplayWindows.containsKey(remote.index) &&
                          _openDisplayWindows[remote.index] !=
                              stateGlobal.windowId;
                  final savedMapping = _prefs.mappingFor(_topologySig);
                  final mappedLocal = savedMapping[remote.index];

                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: isCurrent ? accent.withOpacity(0.10) : cardBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isCurrent ? accent.withOpacity(0.55) : borderColor,
                      ),
                    ),
                    child: Row(
                      children: [
                        // Display badge + click to focus/switch
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(4),
                            onTap: () {
                              widget.onDismissMenu();
                              if (isDetachedElsewhere) {
                                _onDetachDisplay(remote.index);
                              } else if (pi.currentDisplay != remote.index) {
                                openMonitorInTheSameTab(
                                    remote.index, widget.ffi, pi);
                              }
                            },
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 11,
                                  backgroundColor: isCurrent
                                      ? accent
                                      : (isDetachedElsewhere
                                          ? Colors.teal
                                          : Colors.grey),
                                  child: Text(
                                    '${remote.index + 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            _tr('屏幕 ${remote.index + 1}',
                                                'Display ${remote.index + 1}'),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (remote.isPrimary) ...[
                                            const SizedBox(width: 4),
                                            Text(
                                              _tr('主屏', 'Main'),
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: accent,
                                              ),
                                            ),
                                          ],
                                          if (isDetachedElsewhere) ...[
                                            const SizedBox(width: 4),
                                            Text(
                                              _tr('独立窗', 'Detached'),
                                              style: const TextStyle(
                                                fontSize: 10,
                                                color: Colors.teal,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        remote.resolutionLabel,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: theme.textTheme.bodySmall?.color
                                              ?.withOpacity(0.75),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Target local monitor picker (when >= 2 local monitors)
                        if (_localMonitors.length > 1)
                          SizedBox(
                            height: 26,
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<int?>(
                                value: _localMonitors.any((m) => m.index == mappedLocal)
                                    ? mappedLocal
                                    : null,
                                isDense: true,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: theme.textTheme.bodyMedium?.color,
                                ),
                                hint: Text(
                                  _tr('自动', 'Auto'),
                                  style: const TextStyle(fontSize: 11),
                                ),
                                items: [
                                  DropdownMenuItem<int?>(
                                    value: null,
                                    child: Text(_tr('自动', 'Auto'),
                                        style: const TextStyle(fontSize: 11)),
                                  ),
                                  ...MultiScreenPlanner.sortLocalMonitors(
                                          _localMonitors)
                                      .asMap()
                                      .entries
                                      .map((entry) {
                                    final pos = entry.key;
                                    final m = entry.value;
                                    return DropdownMenuItem<int?>(
                                      value: m.index,
                                      child: Text(
                                        _tr('→本地${pos + 1}', '→Local ${pos + 1}'),
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    );
                                  }),
                                ],
                                onChanged: (val) =>
                                    _onSelectMapping(remote.index, val),
                              ),
                            ),
                          ),

                        // Detach into independent window on best free local screen
                        Tooltip(
                          message: _tr('弹出到独立窗口', 'Open in independent window'),
                          child: IconButton(
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(
                                minWidth: 28, minHeight: 28),
                            onPressed: _loading
                                ? null
                                : () => _onDetachDisplay(remote.index),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),

          const Divider(height: 12),

          // Fill mode selector
          Row(
            children: [
              Text(
                _tr('铺满方式:', 'Fill Mode:'),
                style: const TextStyle(fontSize: 11),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    _buildModeChip(
                      MultiScreenFillMode.borderlessFill,
                      _tr('无边框铺满', 'Borderless'),
                    ),
                    _buildModeChip(
                      MultiScreenFillMode.nativeFullscreen,
                      _tr('原生全屏', 'Fullscreen'),
                    ),
                    _buildModeChip(
                      MultiScreenFillMode.windowedTile,
                      _tr('窗口平铺', 'Tile'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),

          // Auto-spread toggle
          InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () => _updatePrefs(
              _prefs.copyWith(autoSpreadOnConnect: !_prefs.autoSpreadOnConnect),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: Checkbox(
                      value: _prefs.autoSpreadOnConnect,
                      onChanged: (v) {
                        if (v == null) return;
                        _updatePrefs(_prefs.copyWith(autoSpreadOnConnect: v));
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _tr('连接此主机时自动展开多屏', 'Auto-spread monitors on connect'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeChip(MultiScreenFillMode mode, String label) {
    final selected = _prefs.fillMode == mode;
    final accent = MyTheme.accent;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _updatePrefs(_prefs.copyWith(fillMode: mode)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? accent : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : Colors.grey.withOpacity(0.5),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: selected ? Colors.white : null,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
