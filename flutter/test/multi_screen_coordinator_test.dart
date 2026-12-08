import 'dart:ui';

import 'package:flutter_hbb/desktop/widgets/multi_screen_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MultiScreenPlanner', () {
    final threeLocalMonitors = <LocalMonitorInfo>[
      // Intentionally unsorted order: middle, right, left
      const LocalMonitorInfo(
        index: 0,
        name: 'Built-in Retina XDR',
        frame: Rect.fromLTWH(0, 0, 1800, 1169),
        visibleFrame: Rect.fromLTWH(0, 37, 1800, 1072),
        scaleFactor: 2.0,
        isPrimary: true,
      ),
      const LocalMonitorInfo(
        index: 1,
        name: 'Right 5K',
        frame: Rect.fromLTWH(1800, -135, 2560, 1440),
        visibleFrame: Rect.fromLTWH(1800, -110, 2560, 1415),
        scaleFactor: 2.0,
      ),
      const LocalMonitorInfo(
        index: 2,
        name: 'Left 5K',
        frame: Rect.fromLTWH(-2560, -135, 2560, 1440),
        visibleFrame: Rect.fromLTWH(-2560, -110, 2560, 1415),
        scaleFactor: 2.0,
      ),
    ];

    final threeRemoteDisplays = <RemoteMonitorInfo>[
      const RemoteMonitorInfo(
          index: 0, x: 0, y: 0, width: 3600, height: 2338, isPrimary: true),
      const RemoteMonitorInfo(
          index: 1, x: 3600, y: 0, width: 5120, height: 2880),
      const RemoteMonitorInfo(
          index: 2, x: -5120, y: 0, width: 5120, height: 2880),
    ];

    test('spatial sorting maps 3 remote screens to 3 local monitors left-to-right',
        () {
      final plan = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: threeLocalMonitors,
        remoteDisplays: threeRemoteDisplays,
        currentRemoteDisplay: 0,
        currentLocalMonitorIndex: 0,
        fillMode: MultiScreenFillMode.borderlessFill,
      );

      expect(plan.length, 3);
      final byRemote = {for (final a in plan) a.remoteDisplayIndex: a};

      // Left remote (2) -> Left local (2)
      expect(byRemote[2]!.localMonitorIndex, 2);
      expect(byRemote[2]!.targetRect, threeLocalMonitors[2].visibleFrame);
      expect(byRemote[2]!.reuseCurrentWindow, isFalse);

      // Middle remote (0) -> Middle local (0), reuses current window
      expect(byRemote[0]!.localMonitorIndex, 0);
      expect(byRemote[0]!.targetRect, threeLocalMonitors[0].visibleFrame);
      expect(byRemote[0]!.reuseCurrentWindow, isTrue);

      // Right remote (1) -> Right local (1)
      expect(byRemote[1]!.localMonitorIndex, 1);
      expect(byRemote[1]!.targetRect, threeLocalMonitors[1].visibleFrame);
      expect(byRemote[1]!.reuseCurrentWindow, isFalse);
    });

    test('custom mapping overrides spatial defaults cleanly', () {
      final plan = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: threeLocalMonitors,
        remoteDisplays: threeRemoteDisplays,
        currentRemoteDisplay: 0,
        fillMode: MultiScreenFillMode.nativeFullscreen,
        customMapping: {0: 1, 1: 2},
      );

      expect(plan.length, 3);
      final byRemote = {for (final a in plan) a.remoteDisplayIndex: a};
      expect(byRemote[0]!.localMonitorIndex, 1);
      expect(byRemote[0]!.targetRect, threeLocalMonitors[1].frame);
      expect(byRemote[1]!.localMonitorIndex, 2);
      expect(byRemote[2]!.localMonitorIndex, 0);
    });

    test('single local monitor falls back to ergonomic 3-screen tiling', () {
      final plan = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: [threeLocalMonitors[0]],
        remoteDisplays: threeRemoteDisplays,
        currentRemoteDisplay: 0,
        fillMode: MultiScreenFillMode.borderlessFill,
      );

      expect(plan.length, 3);
      expect(plan.every((a) => a.fillMode == MultiScreenFillMode.windowedTile),
          isTrue);
      // Verify no two tiled windows overlap
      for (int i = 0; i < plan.length; i++) {
        for (int j = i + 1; j < plan.length; j++) {
          final inter = plan[i].targetRect.intersect(plan[j].targetRect);
          expect(inter.width <= 0 || inter.height <= 0, isTrue);
        }
      }
      // Verify all tiles fit within visibleFrame
      final area = threeLocalMonitors[0].visibleFrame;
      for (final a in plan) {
        expect(a.targetRect.left >= area.left - 0.01, isTrue);
        expect(a.targetRect.top >= area.top - 0.01, isTrue);
        expect(a.targetRect.right <= area.right + 0.01, isTrue);
        expect(a.targetRect.bottom <= area.bottom + 0.01, isTrue);
      }
    });

    test('pickBestMonitorForDetach prefers unoccupied secondary monitor', () {
      final chosen = MultiScreenPlanner.pickBestMonitorForDetach(
        localMonitors: threeLocalMonitors,
        remoteDisplayIndex: 1,
        currentLocalIndex: 0,
        occupiedLocalIndices: {0, 2},
      );
      expect(chosen?.index, 1);
    });

    test('PeerMultiScreenPrefs round-trips JSON cleanly', () {
      final sig = MultiScreenPlanner.topologySignature(threeLocalMonitors);
      final original = PeerMultiScreenPrefs(
        fillMode: MultiScreenFillMode.borderlessFill,
        autoSpreadOnConnect: true,
        mappingsByTopology: {
          sig: {0: 1, 1: 2, 2: 0},
        },
      );
      final restored = PeerMultiScreenPrefs.decode(original.encode());
      expect(restored.fillMode, MultiScreenFillMode.borderlessFill);
      expect(restored.autoSpreadOnConnect, isTrue);
      expect(restored.mappingFor(sig), {0: 1, 1: 2, 2: 0});
    });

    test('findMonitorForWindow locates monitor containing window center', () {
      final found = MultiScreenPlanner.findMonitorForWindow(
        threeLocalMonitors,
        const Rect.fromLTWH(2000, 100, 1000, 700),
      );
      expect(found?.index, 1);
    });

    test('3 remote displays on 2 local monitors maps first 2 cleanly and optionally tiles overflow', () {
      final twoLocals = [threeLocalMonitors[0], threeLocalMonitors[1]];
      final noOverflow = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: twoLocals,
        remoteDisplays: threeRemoteDisplays,
        currentRemoteDisplay: 0,
      );
      expect(noOverflow.length, 2);

      final withOverflow = MultiScreenPlanner.buildSpreadPlan(
        localMonitors: twoLocals,
        remoteDisplays: threeRemoteDisplays,
        currentRemoteDisplay: 0,
        includeOverflowAsTiled: true,
      );
      expect(withOverflow.length, 3);
      expect(withOverflow.last.fillMode, MultiScreenFillMode.windowedTile);
    });

    test('DisplayWindowAssignment round-trips JSON cleanly', () {
      const a = DisplayWindowAssignment(
        remoteDisplayIndex: 2,
        localMonitorIndex: 1,
        targetRect: Rect.fromLTRB(1800, -110, 4360, 1305),
        fillMode: MultiScreenFillMode.borderlessFill,
        reuseCurrentWindow: false,
      );
      final restored = DisplayWindowAssignment.fromJson(a.toJson());
      expect(restored.remoteDisplayIndex, 2);
      expect(restored.localMonitorIndex, 1);
      expect(restored.targetRect, a.targetRect);
      expect(restored.fillMode, MultiScreenFillMode.borderlessFill);
      expect(restored.reuseCurrentWindow, isFalse);
    });
  });
}
