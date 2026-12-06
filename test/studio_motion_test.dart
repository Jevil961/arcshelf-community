import 'package:arcshelf/widgets/studio_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(
  Widget child, {
  MediaQueryData media = const MediaQueryData(),
  bool visible = true,
}) => MaterialApp(
  home: MediaQuery(
    data: media,
    child: TickerMode(
      enabled: visible,
      child: Center(child: child),
    ),
  ),
);

void main() {
  for (final media in [
    const MediaQueryData(disableAnimations: true),
    const MediaQueryData(accessibleNavigation: true),
  ]) {
    testWidgets(
      'accessibility preferences show final state immediately: $media',
      (tester) async {
        var taps = 0;
        await tester.pumpWidget(
          _host(
            StudioReveal(
              delay: const Duration(seconds: 1),
              child: StudioPressable(
                onTap: () => taps++,
                child: const SizedBox(width: 120, height: 100),
              ),
            ),
            media: media,
          ),
        );
        expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, 1);
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(StudioPressable)),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
          1,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(taps, 1);
      },
    );
  }

  testWidgets('press triggers one tap and a long press never triggers a tap', (
    tester,
  ) async {
    var taps = 0;
    var holds = 0;
    await tester.pumpWidget(
      _host(
        StudioPressable(
          onTap: () => taps++,
          onLongPress: () => holds++,
          child: const SizedBox(width: 120, height: 100),
        ),
      ),
    );
    await tester.tap(find.byType(StudioPressable));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.longPress(find.byType(StudioPressable));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(holds, 1);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scroll cancellation restores the card without opening it', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          height: 300,
          child: ListView(
            children: [
              StudioPressable(
                onTap: () => taps++,
                child: const SizedBox(width: 200, height: 180),
              ),
              const SizedBox(height: 1000),
            ],
          ),
        ),
      ),
    );
    await tester.drag(find.byType(StudioPressable), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });

  testWidgets('reveals replay explicitly and preserve the child state', (
    tester,
  ) async {
    final childKey = GlobalKey();
    Widget reveal(int replay) => _host(
      StudioReveal(
        replayKey: replay,
        child: _StateProbe(key: childKey),
      ),
    );
    await tester.pumpWidget(reveal(1));
    await tester.pumpAndSettle();
    final originalState = tester.state(find.byKey(childKey));
    await tester.pumpWidget(reveal(1));
    expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, 1);
    await tester.pumpWidget(reveal(2));
    expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, 0);
    expect(tester.state(find.byKey(childKey)), same(originalState));
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, 1);
  });

  testWidgets('a hidden tab has no unfinished reveal', (tester) async {
    await tester.pumpWidget(
      _host(
        const StudioReveal(
          delay: Duration(seconds: 1),
          child: SizedBox(width: 100, height: 100),
        ),
        visible: false,
      ),
    );
    expect(tester.widget<Opacity>(find.byType(Opacity).last).opacity, 1);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}

class _StateProbe extends StatefulWidget {
  const _StateProbe({super.key});

  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  @override
  Widget build(BuildContext context) => const SizedBox(width: 100, height: 100);
}
