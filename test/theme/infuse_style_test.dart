import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/theme/infuse_style.dart';
import 'package:plezy/theme/mono_theme.dart';

void main() {
  group('InfuseStyle', () {
    testWidgets('uses Infuse orange for built-in monochrome dark and light themes', (tester) async {
      late Color darkAccent;
      late Color darkOnAccent;
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: Builder(
            builder: (context) {
              darkAccent = InfuseStyle.accentOf(context);
              darkOnAccent = InfuseStyle.onAccentOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(darkAccent, InfuseStyle.orange);
      expect(darkOnAccent, const Color(0xFF111215));

      late Color lightAccent;
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('light'),
          theme: monoTheme(MonoPalette.light),
          home: Builder(
            builder: (context) {
              lightAccent = InfuseStyle.accentOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(lightAccent, InfuseStyle.orangeLight);
    });

    testWidgets('preserves explicit non-monochrome preset accents', (tester) async {
      late Color glacierAccent;
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(MonoPalette.glacier),
          home: Builder(
            builder: (context) {
              glacierAccent = InfuseStyle.accentOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(glacierAccent, MonoPalette.glacier.accent);
    });

    testWidgets('falls back safely when MonoTokens extension is absent', (tester) async {
      late Color accent;
      late Color sidebar;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) {
              accent = InfuseStyle.accentOf(context);
              sidebar = InfuseStyle.sidebarFill(context);
              return const InfuseGlass(child: Text('HUD'));
            },
          ),
        ),
      );
      expect(accent, InfuseStyle.orange);
      expect(sidebar.a, greaterThan(0));
      expect(find.text('HUD'), findsOneWidget);
    });
  });
}
