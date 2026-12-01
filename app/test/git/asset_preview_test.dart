import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/asset_preview.dart';
import 'package:godothub/git/git_commit_bar.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/asset_header.dart';
import 'package:godothub/logic/format_bytes.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

int _crc(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var i = 0; i < 8; i++) {
      c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

/// A real, decodable RGBA png of [w] x [h] filled with [rgba] (a pixel function can override it).
Uint8List png(int w, int h, {List<int> rgba = const [200, 40, 40, 255], List<int> Function(int x, int y)? pixel}) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    for (var x = 0; x < w; x++) {
      raw.add(pixel?.call(x, y) ?? rgba);
    }
  }
  final out = BytesBuilder()..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    final body = [...type.codeUnits, ...data];
    final crc = ByteData(4)..setUint32(0, _crc(body));
    out
      ..add(len.buffer.asUint8List())
      ..add(body)
      ..add(crc.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  chunk('IHDR', ihdr.buffer.asUint8List());
  chunk('IDAT', ZLibCodec().encode(raw.toBytes()));
  chunk('IEND', const []);
  return out.toBytes();
}

BlobInfo blob(Uint8List? bytes, {int? size, bool lfs = false}) =>
    BlobInfo(bytes: bytes, size: BigInt.from(size ?? bytes?.length ?? 0), exists: true, isLfsPointer: lfs);

Uint8List wav(int seconds, {int rate = 8000}) {
  final data = rate * seconds;
  final b = ByteData(44 + data);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate, Endian.little);
  b.setUint16(32, 1, Endian.little);
  b.setUint16(34, 8, Endian.little);
  tag(36, 'data');
  b.setUint32(40, data, Endian.little);
  return b.buffer.asUint8List();
}

Uint8List ogg({required int rate, required int samples}) {
  Uint8List page(List<int> payload, int granule, int flags) {
    final h = ByteData(28);
    for (var i = 0; i < 4; i++) {
      h.setUint8(i, 'OggS'.codeUnitAt(i));
    }
    h.setUint8(5, flags);
    h.setUint32(6, granule & 0xFFFFFFFF, Endian.little);
    h.setUint32(10, granule ~/ 4294967296, Endian.little);
    h.setUint8(26, 1);
    h.setUint8(27, payload.length);
    return Uint8List.fromList([...h.buffer.asUint8List(), ...payload]);
  }

  final ident = ByteData(30)
    ..setUint8(0, 1)
    ..setUint8(11, 2)
    ..setUint32(12, rate, Endian.little);
  final head = ident.buffer.asUint8List();
  head.setAll(1, 'vorbis'.codeUnits);
  return Uint8List.fromList([...page(head, 0, 2), ...page(List.filled(20, 7), samples, 4)]);
}

Widget host(Widget child, {double width = 460, double scale = 1, TextDirection direction = TextDirection.ltr}) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: SizedBox(width: width, height: 700, child: child),
    ),
  ),
);

Widget preview(String file, {String revA = 'HEAD', String revB = ':0'}) =>
    AssetPreview(projectPath: base.demo.path, file: file, revA: revA, revB: revB);

Widget sidebar({double width = 1000, double scale = 1, TextDirection direction = TextDirection.ltr, bool expanded = true}) => MediaQuery(
  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
  child: Directionality(
    textDirection: direction,
    child: SizedBox(
      width: width,
      height: 1000,
      child: GitSidebar(
        project: base.demo,
        onClose: () {},
        onRefresh: () {},
        layout: expanded ? const GitSidebarLayout(expanded: true, canExpand: true, listWidth: 360) : const GitSidebarLayout(),
      ),
    ),
  ),
);

void main() {
  late FakeRustApi rust;
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
    await base.loadFont('MapleMono', ['assets/fonts/maple-mono-nf-400.ttf', 'assets/fonts/maple-mono-nf-500.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    rust = installFakeRust();
    base.rust = rust;
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
    GitSidebar.lastTab = GitTab.changes;
  });

  String text(WidgetTester tester, Finder f) =>
      tester.widgetList<Text>(f).map((t) => t.data ?? t.textSpan?.toPlainText() ?? '').join(' | ');

  group('headers', () {
    test('reads image sizes from png, gif, bmp, jpeg and webp headers', () {
      expect(readImageSize(png(7, 3)), (width: 7, height: 3));
      final gif = Uint8List.fromList([...'GIF89a'.codeUnits, 5, 0, 9, 0, 0, 0, 0, 0, 0, 0]);
      expect(readImageSize(gif), (width: 5, height: 9));
      final bmp = ByteData(30)
        ..setUint8(0, 0x42)
        ..setUint8(1, 0x4D)
        ..setInt32(18, 11, Endian.little)
        ..setInt32(22, -13, Endian.little);
      expect(readImageSize(bmp.buffer.asUint8List()), (width: 11, height: 13));
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xC0, 0, 11, 8, 0, 20, 0, 30, 3]);
      expect(readImageSize(jpeg), (width: 30, height: 20));
      final webp = ByteData(30);
      for (final (o, s) in [(0, 'RIFF'), (8, 'WEBP'), (12, 'VP8X')]) {
        for (var i = 0; i < 4; i++) {
          webp.setUint8(o + i, s.codeUnitAt(i));
        }
      }
      webp.setUint8(24, 99); // width - 1
      webp.setUint8(27, 49); // height - 1
      expect(readImageSize(webp.buffer.asUint8List()), (width: 100, height: 50));
      expect(readImageSize(Uint8List(4)), isNull);
      expect(readImageSize(Uint8List(0)), isNull);
    });

    test('reads the duration of a wav and an ogg and gives up on anything else', () {
      expect(readAudioInfo(wav(3))?.duration, const Duration(seconds: 3));
      expect(readAudioInfo(wav(3))?.sampleRate, 8000);
      final o = readAudioInfo(ogg(rate: 44100, samples: 88200));
      expect(o?.duration, const Duration(seconds: 2));
      expect(o?.channels, 2);
      expect(
        readAudioInfo(Uint8List.fromList([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])),
        isNull,
        reason: 'mp3 has no header duration',
      );
      expect(readAudioInfo(Uint8List(3)), isNull);
      expect(readAudioInfo(wav(1).sublist(0, 20)), isNull, reason: 'cut short');
    });

    test('asset kinds follow the extension and unknown files stay text', () {
      expect(assetKindOf('art/Hero.PNG'), AssetKind.image);
      expect(assetKindOf('ui/icon.svg'), AssetKind.svg);
      expect(assetKindOf('sfx/jump.ogg'), AssetKind.audio);
      expect(assetKindOf('mesh/tree.glb'), AssetKind.model);
      expect(assetKindOf('player.gd'), isNull);
      expect(assetKindOf('noext'), isNull);
    });

    test('formats a duration and a size change', () {
      expect(formatDuration(const Duration(seconds: 83)), '1:23');
      expect(formatDuration(const Duration(milliseconds: 2500)), '2.50 s');
      expect(formatSizeDelta(100, 150, (n) => '$n B'), '+50 B (+50%)');
      expect(formatSizeDelta(200, 100, (n) => '$n B'), '−100 B (−50%)');
      expect(formatSizeDelta(100, 100, (n) => '$n B'), isNull);
    });
  });

  group('AssetPreview', () {
    Future<FakeGitRepo> pump(WidgetTester tester, Widget body, {Map<String, BlobInfo> blobs = const {}}) async {
      final repo = FakeGitRepo()..blobs = blobs;
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(tester, body: body, size: const Size(1000, 1800));
      await base.settle(tester);
      return repo;
    }

    Finder inside(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text));

    testWidgets('changed png shows before and after with dimensions and byte sizes', (tester) async {
      await pump(
        tester,
        host(preview('art/hero.png')),
        blobs: {'art/hero.png:HEAD': blob(png(16, 8)), 'art/hero.png::0': blob(png(32, 24))},
      );
      final b = find.byKey(const ValueKey('asset-before'));
      final a = find.byKey(const ValueKey('asset-after'));
      expect(b, findsOneWidget);
      expect(a, findsOneWidget);
      expect(text(tester, inside('asset-before')), contains('16 × 8 px'));
      expect(text(tester, inside('asset-after')), contains('32 × 24 px'));
      expect(find.descendant(of: b, matching: find.byKey(const ValueKey('asset-checker'))), findsOneWidget);
      expect(text(tester, inside('asset-after')), contains('KB'));
      expect(find.byKey(const ValueKey('asset-delta')), findsOneWidget);
      expect(tester.getTopLeft(a).dx, greaterThan(tester.getTopLeft(b).dx), reason: 'side by side at 460');
    });

    testWidgets('an image with more than 64 megapixels in its header is not decoded and says so', (tester) async {
      final huge = png(2, 2);
      // IHDR width and height sit at bytes 16 to 23, big endian: 20000 x 20000 is 400 megapixels.
      final header = ByteData.sublistView(huge);
      header.setUint32(16, 20000);
      header.setUint32(20, 20000);
      await pump(tester, host(preview('a.png')), blobs: {'a.png:HEAD': blob(huge), 'a.png::0': blob(png(8, 8))});
      expect(find.byKey(const ValueKey('asset-note')), findsOneWidget);
      expect(
        find.text(g('asset_too_many_pixels', {'width': '20000', 'height': '20000', 'size': formatBytes(huge.length)})),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('asset-before')), matching: find.byKey(const ValueKey('asset-image'))),
        findsNothing,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('asset-after')), matching: find.byKey(const ValueKey('asset-image'))),
        findsOneWidget,
      );
    });

    testWidgets('stacks the panels at narrow widths', (tester) async {
      await pump(tester, host(preview('a.png'), width: 280), blobs: {'a.png:HEAD': blob(png(4, 4)), 'a.png::0': blob(png(8, 8))});
      final b = tester.getTopLeft(find.byKey(const ValueKey('asset-before')));
      final a = tester.getTopLeft(find.byKey(const ValueKey('asset-after')));
      expect(a.dy, greaterThan(b.dy));
      expect(a.dx, b.dx);
    });

    testWidgets('added image shows only after', (tester) async {
      await pump(
        tester,
        host(preview('a.png', revA: ':0', revB: 'WORKTREE')),
        blobs: {'a.png:WORKTREE': blob(png(4, 4))},
      );
      expect(find.byKey(const ValueKey('asset-before')), findsNothing);
      expect(find.byKey(const ValueKey('asset-after')), findsOneWidget);
      expect(find.text(g('asset_only_after')), findsOneWidget);
      expect(find.byKey(const ValueKey('asset-delta')), findsNothing);
    });

    testWidgets('deleted shows only before', (tester) async {
      await pump(tester, host(preview('a.png')), blobs: {'a.png:HEAD': blob(png(4, 4))});
      expect(find.byKey(const ValueKey('asset-before')), findsOneWidget);
      expect(find.byKey(const ValueKey('asset-after')), findsNothing);
      expect(find.text(g('asset_only_before')), findsOneWidget);
    });

    testWidgets('a revision that is empty is not asked for', (tester) async {
      final repo = await pump(tester, host(preview('a.png', revA: '')), blobs: {'a.png::0': blob(png(4, 4))});
      expect(repo.blobCalls, ['a.png::0']);
    });

    testWidgets('audio file shows size and duration when readable', (tester) async {
      await pump(tester, host(preview('sfx/jump.wav')), blobs: {'sfx/jump.wav:HEAD': blob(wav(2)), 'sfx/jump.wav::0': blob(wav(5))});
      final after = text(tester, inside('asset-after'));
      expect(after, contains(g('asset_duration', {'time': '5.00 s'})));
      expect(after, contains('KB'));
      expect(after, contains('8000 Hz'));
    });

    testWidgets('audio with no readable header says the duration is unknown', (tester) async {
      await pump(
        tester,
        host(preview('sfx/song.mp3')),
        blobs: {'sfx/song.mp3:HEAD': blob(Uint8List(2000)), 'sfx/song.mp3::0': blob(Uint8List(3000))},
      );
      expect(find.text(g('asset_duration_unknown')), findsNWidgets(2));
    });

    testWidgets('unknown binary shows sizes only', (tester) async {
      await pump(
        tester,
        host(preview('mesh/tree.glb')),
        blobs: {'mesh/tree.glb:HEAD': blob(Uint8List(2048)), 'mesh/tree.glb::0': blob(Uint8List(4096))},
      );
      expect(find.text(g('asset_no_preview')), findsNWidgets(2));
      expect(find.byKey(const ValueKey('asset-image')), findsNothing);
      expect(find.text('2.0 KB'), findsOneWidget);
      expect(find.text('4.0 KB'), findsOneWidget);
      expect(text(tester, find.byKey(const ValueKey('asset-delta'))), g('asset_size_change', {'delta': '+2.0 KB (+100%)'}));
    });

    testWidgets('over the cap shows a note not the bytes', (tester) async {
      await pump(
        tester,
        host(preview('art/huge.png')),
        blobs: {
          'art/huge.png:HEAD': blob(png(4, 4)),
          'art/huge.png::0': blob(null, size: 40 * 1024 * 1024),
        },
      );
      expect(find.text(g('asset_too_large', {'size': '40.0 MB', 'limit': '25.0 MB'})), findsOneWidget);
      expect(find.byKey(const ValueKey('asset-image')), findsOneWidget, reason: 'only the small side has a picture');
    });

    testWidgets('an LFS pointer shows a note with the real size', (tester) async {
      await pump(
        tester,
        host(preview('art/big.psd')),
        blobs: {
          'art/big.psd:HEAD': blob(null, size: 123 * 1024 * 1024, lfs: true),
          'art/big.psd::0': blob(null, size: 125 * 1024 * 1024, lfs: true),
        },
      );
      expect(find.text(g('asset_lfs', {'size': '123.0 MB'})), findsOneWidget);
      expect(find.text(g('asset_lfs', {'size': '125.0 MB'})), findsOneWidget);
    });

    testWidgets('a svg is drawn, and a broken image shows a note instead of an error', (tester) async {
      final svg = Uint8List.fromList(
        '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>'.codeUnits,
      );
      await pump(tester, host(preview('ui/icon.svg')), blobs: {'ui/icon.svg:HEAD': blob(svg), 'ui/icon.svg::0': blob(svg)});
      expect(find.byKey(const ValueKey('asset-svg')), findsNWidgets(2));
      await pump(
        tester,
        host(preview('a.png')),
        blobs: {
          'a.png:HEAD': blob(Uint8List.fromList([1, 2, 3, 4])),
          'a.png::0': blob(png(2, 2)),
        },
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed load says so', (tester) async {
      FakeGitRepo().install(rust);
      rust.on(
        'crateApiGitGitBlobAt',
        ({required String path, required String file, required String rev}) async => throw 'cannot read the file',
      );
      await base.pumpHost(tester, body: host(preview('a.png')));
      await base.settle(tester);
      expect(find.textContaining('cannot read the file'), findsOneWidget);
    });

    for (final c in [
      (name: '280', width: 280.0, scale: 1.0, dir: TextDirection.ltr),
      (name: '280 at 1.3x text', width: 280.0, scale: 1.3, dir: TextDirection.ltr),
      (name: '280 RTL', width: 280.0, scale: 1.0, dir: TextDirection.rtl),
      (name: '280 RTL at 1.3x text', width: 280.0, scale: 1.3, dir: TextDirection.rtl),
    ]) {
      testWidgets('does not overflow at ${c.name}', (tester) async {
        const long = 'a/very/long/path/to/an/image/with/a/long/name.png';
        final blobs = {
          '$long:HEAD': blob(png(64, 32)),
          '$long::0': blob(png(300, 200)),
          'sfx/a.wav:HEAD': blob(wav(70)),
          'sfx/a.wav::0': blob(null, size: 90 * 1024 * 1024),
          'x/b.psd:HEAD': blob(null, size: 123 * 1024 * 1024, lfs: true),
          'x/b.psd::0': blob(Uint8List(5000)),
        };
        for (final file in [long, 'sfx/a.wav', 'x/b.psd']) {
          await pump(
            tester,
            host(preview(file), width: c.width, scale: c.scale, direction: c.dir),
            blobs: blobs,
          );
          expect(tester.takeException(), isNull, reason: '${c.name} $file');
        }
      });
    }
  });

  group('in the diff pane', () {
    Future<FakeGitRepo> pumpSidebar(WidgetTester tester, FakeGitRepo repo, {bool on = true}) async {
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true, gitAssetPreview: on),
        body: sidebar(),
      );
      await base.settle(tester);
      return repo;
    }

    testWidgets('an unstaged image compares the index with the working tree, a staged one HEAD with the index', (tester) async {
      final repo = await pumpSidebar(
        tester,
        FakeGitRepo(
          files: const [GitChangedFile(path: 'hero.png', status: 'MM')],
        )..blobs = {'hero.png:HEAD': blob(png(4, 4)), 'hero.png::0': blob(png(4, 4)), 'hero.png:WORKTREE': blob(png(8, 8))},
      );
      await tester.tap(find.byKey(const ValueKey('u:hero.png')));
      await base.settle(tester);
      expect(repo.blobCalls, ['hero.png::0', 'hero.png:WORKTREE']);
      expect(find.byKey(const ValueKey('asset-before')), findsOneWidget);
      expect(find.byKey(const ValueKey('asset-after')), findsOneWidget);
      repo.blobCalls.clear();
      await tester.tap(find.byKey(const ValueKey('s:hero.png')));
      await base.settle(tester);
      expect(repo.blobCalls, ['hero.png:HEAD', 'hero.png::0']);
    });

    testWidgets('with the setting off and for files that are not assets the diff is unchanged', (tester) async {
      final off = await pumpSidebar(
        tester,
        FakeGitRepo(
          files: const [GitChangedFile(path: 'hero.png', status: ' M')],
        ),
        on: false,
      );
      await tester.tap(find.byKey(const ValueKey('u:hero.png')));
      await base.settle(tester);
      expect(find.byKey(const ValueKey('asset-before')), findsNothing);
      expect(off.blobCalls, isEmpty);

      final on = await pumpSidebar(
        tester,
        FakeGitRepo(
          files: const [GitChangedFile(path: 'player.gd', status: ' M')],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('u:player.gd')));
      await base.settle(tester);
      expect(on.blobCalls, isEmpty);
    });
  });

  group('large file warning', () {
    final big = [LargeStagedFile(path: 'art/huge.psd', size: BigInt.from(80 * 1024 * 1024))];

    Future<FakeGitRepo> pumpSidebar(
      WidgetTester tester, {
      bool on = true,
      List<LargeStagedFile>? large,
      String file = 'art/huge.psd',
      double width = 1000,
      double scale = 1,
      TextDirection direction = TextDirection.ltr,
    }) async {
      final repo = FakeGitRepo(
        files: [GitChangedFile(path: file, status: 'A ')],
      )..largeStaged = large ?? big;
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true, gitAssetPreview: on),
        body: sidebar(width: width, scale: scale, direction: direction, expanded: width >= 1000),
      );
      await base.settle(tester);
      return repo;
    }

    testWidgets('large file warning appears in the commit bar when a staged file exceeds 50 MB and LFS is off', (tester) async {
      final repo = await pumpSidebar(tester);
      expect(find.byKey(const ValueKey('git-large-warning')), findsOneWidget);
      expect(find.text(g('asset_large_one', {'file': 'art/huge.psd', 'size': '80.0 MB'})), findsOneWidget);
      expect(repo.largeCalls, [BigInt.from(gitLargeFileBytes)]);
      expect(find.byKey(const ValueKey('git-commit-button')), findsOneWidget, reason: 'the commit is still possible');
    });

    testWidgets('with nothing staged the warning measures everything the commit will stage', (tester) async {
      final repo = FakeGitRepo(
        files: const [GitChangedFile(path: 'art/huge.psd', status: '??')],
      )..largePending = [LargeStagedFile(path: 'art/huge.psd', size: BigInt.from(80 * 1024 * 1024))];
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true, gitAssetPreview: true),
        body: sidebar(width: 1000, scale: 1, direction: TextDirection.ltr, expanded: true),
      );
      await base.settle(tester);
      expect(find.byKey(const ValueKey('git-large-warning')), findsOneWidget);
      expect(repo.pendingCalls, [BigInt.from(gitLargeFileBytes)]);
      expect(repo.largeCalls, isEmpty);
    });

    testWidgets('several files are counted and the biggest is named', (tester) async {
      await pumpSidebar(
        tester,
        large: [
          LargeStagedFile(path: 'a.psd', size: BigInt.from(90 * 1024 * 1024)),
          LargeStagedFile(path: 'b.psd', size: BigInt.from(60 * 1024 * 1024)),
        ],
      );
      expect(find.text(g('asset_large_many', {'count': '2', 'file': 'a.psd', 'size': '90.0 MB'})), findsOneWidget);
    });

    testWidgets('no warning when nothing is over the limit or the setting is off', (tester) async {
      await pumpSidebar(tester, large: const []);
      expect(find.byKey(const ValueKey('git-large-warning')), findsNothing);
      await pumpSidebar(tester, on: false);
      expect(find.byKey(const ValueKey('git-large-warning')), findsNothing);
    });

    for (final c in [(name: '280', scale: 1.0, dir: TextDirection.ltr), (name: '280 RTL at 1.3x', scale: 1.3, dir: TextDirection.rtl)]) {
      testWidgets('the warning does not overflow at ${c.name}', (tester) async {
        const long = 'a/very/long/folder/name/that/keeps/going/huge.psd';
        await pumpSidebar(
          tester,
          file: long,
          large: [LargeStagedFile(path: long, size: BigInt.from(80 * 1024 * 1024))],
          width: 280,
          scale: c.scale,
          direction: c.dir,
        );
        expect(find.byKey(const ValueKey('git-large-warning')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
