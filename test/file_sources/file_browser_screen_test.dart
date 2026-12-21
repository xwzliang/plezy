import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/screens/file_browser_screen.dart';
import 'package:plezy/services/settings_service.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';

const _longName = '电影与电视剧收藏文件夹特别长的名字用来测试换行和省略号';

class _Session extends Fake implements FileSourceSession {
  final visited = <String>[];
  final frames = <String>[];
  int closed = 0;

  @override
  Future<List<FileEntry>> list(List<String> directory) async {
    final path = directory.join('/');
    visited.add(path);
    return switch (path) {
      '' => [
        const FileEntry('Episode 10.mp4'),
        const FileEntry('music', folder: true),
        const FileEntry('Episode 2.mkv', size: 4096),
        const FileEntry('movies', folder: true),
        const FileEntry(_longName, folder: true),
        const FileEntry('Song.FLAC'),
        const FileEntry('notes.txt'),
      ],
      'music' => [
        const FileEntry('.extras', folder: true),
        const FileEntry('.track.flac'),
        const FileEntry('.hidden.MKV'),
        const FileEntry('._Concert.mp4'),
        const FileEntry('Concert.Live.mp4'),
      ],
      'movies' => [const FileEntry('Classics', folder: true)],
      _ => <FileEntry>[],
    };
  }

  @override
  Future<void> close() async {
    closed++;
  }
}

Future<_Session> _show(WidgetTester tester, {double width = 1160, double scale = 1}) async {
  resetSharedPreferencesForTest();
  LocaleSettings.setLocaleSync(AppLocale.en);
  await SettingsService.getInstance();
  final session = _Session();
  await tester.binding.setSurfaceSize(Size(width, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    TranslationProvider(
      child: InputModeTracker(
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, extensions: const [testMonoTokens]),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: FileBrowserScreen(
            source: const FileSource(id: 'test', kind: FileSourceKind.smb, name: 'Media', address: 'nas/media'),
            openSession: (_) async => session,
            loadFrame: (_, path, entry) async {
              session.frames.add([...path, entry.name].join('/'));
              if (entry.name != 'Episode 2.mkv') return null;
              return base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

void main() {
  testWidgets('only videos request frames, reusing previews and fallbacks across layouts', (tester) async {
    final session = await _show(tester);
    expect(session.frames, ['Episode 2.mkv', 'Episode 10.mp4']);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byTooltip(t.settings.listView));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.getSize(find.byType(Image)), const Size(80, 45));
    expect(session.frames, ['Episode 2.mkv', 'Episode 10.mp4']);
    await tester.enterText(find.byType(TextField), '10');
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('groups folders and playable media and remembers the Files layout independently', (tester) async {
    final session = await _show(tester);
    Offset position(String name) => tester.getTopLeft(find.text(name));
    expect(position('movies').dy, position('music').dy);
    expect(position('Episode 2').dy, greaterThan(position('movies').dy));
    expect(position('Episode 2').dx, lessThan(position('Episode 10').dx));
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);
    await tester.tap(find.byTooltip(t.settings.listView));
    await tester.pumpAndSettle();
    expect(position('movies').dy, lessThan(position('music').dy));
    expect(find.text('Episode 2.mkv'), findsOneWidget);
    expect(SettingsService.instance.read(SettingsService.fileBrowserView), ViewMode.list);
    expect(SettingsService.instance.read(SettingsService.viewMode), ViewMode.grid);
    expect(session.visited, ['']);
  });

  testWidgets('excludes dot-prefixed videos from the grid, list, counts and search', (tester) async {
    final session = await _show(tester);
    await tester.tap(find.text('music'));
    await tester.pumpAndSettle();

    expect(session.frames.where((path) => path.startsWith('music/')), ['music/Concert.Live.mp4']);
    expect(find.text('.hidden'), findsNothing);
    expect(find.text('._Concert'), findsNothing);
    expect(find.text('.extras'), findsOneWidget);
    expect(find.text('.track'), findsOneWidget);
    expect(find.text('Concert.Live'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.byTooltip(t.settings.listView));
    await tester.pumpAndSettle();
    expect(find.text('._Concert.mp4'), findsNothing);
    expect(find.text('Concert.Live.mp4'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hidden');
    await tester.pumpAndSettle();
    expect(find.text(t.fileSources.noMatches), findsOneWidget);
  });

  testWidgets('resizes an open grid without reloading the directory', (tester) async {
    final session = await _show(tester);
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(top('movies'), top(_longName));
    await tester.binding.setSurfaceSize(const Size(375, 810));
    await tester.pumpAndSettle();
    expect(top('movies'), top('music'));
    expect(top(_longName), greaterThan(top('music')));
    expect(find.byTooltip(t.settings.listView).hitTestable(), findsOneWidget);
    expect(session.visited, ['']);
  });

  testWidgets('a breadcrumb returns to the filtered root without reopening the share', (tester) async {
    final session = await _show(tester);
    await tester.enterText(find.byType(TextField), 'MOV');
    await tester.pumpAndSettle();
    expect(find.text('music'), findsNothing);
    for (final name in ['movies', 'Classics']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }
    expect(find.text(t.fileSources.empty), findsOneWidget);
    await tester.tap(find.text('Media'));
    await tester.pumpAndSettle();
    expect(find.text('MOV'), findsOneWidget);
    expect(find.text('movies'), findsOneWidget);
    expect(find.text('music'), findsNothing);
    expect(session.visited, ['', 'movies', 'movies/Classics']);
    expect(session.closed, 0);
    await tester.pumpWidget(const SizedBox());
    expect(session.closed, 1);
  });

  testWidgets('long names fit on a narrow display with large text and search can be cleared', (tester) async {
    final session = await _show(tester, width: 340, scale: 1.4);
    expect(find.text(_longName), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(find.text(t.fileSources.noMatches), findsOneWidget);
    await tester.tap(find.text(t.common.clear));
    await tester.pumpAndSettle();
    expect(find.text(_longName), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'episode');
    await tester.pumpAndSettle();
    expect(find.text('Episode 10'), findsOneWidget);
    expect(find.text('movies'), findsNothing);
    expect(session.visited, ['']);
  });
}
