import 'dart:typed_data';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../api/git.dart';
import '../design/design.dart';
import '../logic/asset_header.dart';
import '../logic/format_bytes.dart';
import '../modals/diff_viewer_modal.dart' show DiffSkeleton;
import '../src/rust/api/types.dart';
import '../ui/core/i18n.dart';
import '../ui/reusables/state_panel.dart';
import 'git_actions.dart' show gitTr;

/// Images are decoded at most this many pixels on their longest side, however big the file is.
const assetDecodeMaxSide = 1024;

/// An image whose header declares more pixels than this (about 64 megapixels) is not decoded: it would take gigabytes of memory.
const assetMaxPixels = 64 * 1000 * 1000;

/// An SVG above this is not parsed for the preview.
const assetSvgMaxBytes = 2 * 1024 * 1024;

/// Below this width the before and after panels are stacked instead of side by side.
const assetSideBySideWidth = 400.0;

final _absent = BlobInfo(bytes: null, size: BigInt.zero, exists: false, isLfsPointer: false);

/// Before and after of a binary file in the diff pane: images side by side with dimensions, audio with its duration,
/// anything else with sizes only. Large files and Git LFS pointers get a note instead of bytes.
class AssetPreview extends StatefulWidget {
  const AssetPreview({super.key, required this.projectPath, required this.file, required this.revA, required this.revB, this.revision = 0});

  final String projectPath;
  final String file;

  /// The older side and the newer side: a commit-ish, `:0` (index), `WORKTREE` (disk) or `''` (not there).
  final String revA;
  final String revB;

  /// A change reloads both sides in place, without a loading flash.
  final int revision;

  @override
  State<AssetPreview> createState() => _AssetPreviewState();
}

class _AssetPreviewState extends State<AssetPreview> {
  BlobInfo? _before;
  BlobInfo? _after;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AssetPreview old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath || old.file != widget.file || old.revA != widget.revA || old.revB != widget.revB) {
      _before = null;
      _after = null;
      _load();
    } else if (old.revision != widget.revision) {
      _load();
    }
  }

  @override
  void dispose() {
    _token++;
    super.dispose();
  }

  Future<BlobInfo> _side(String rev) => rev.isEmpty ? Future.value(_absent) : GitApi.blobAt(widget.projectPath, widget.file, rev);

  void _load() {
    final token = ++_token;
    _error = null;
    Future.wait([_side(widget.revA), _side(widget.revB)]).then(
      (sides) {
        if (!mounted || token != _token) return;
        setState(() {
          _before = sides[0];
          _after = sides[1];
        });
      },
      onError: (Object e) {
        if (!mounted || token != _token) return;
        setState(() => _error = '$e');
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(theme.space(5)),
          child: GhStatePanel.error(compact: true, title: ghTr('view_error_title'), message: _error, onRetry: () => setState(_load)),
        ),
      );
    }
    final before = _before;
    final after = _after;
    if (before == null || after == null) return const SingleChildScrollView(child: DiffSkeleton());
    final kind = assetKindOf(widget.file) ?? AssetKind.other;
    final panels = [
      if (before.exists)
        _AssetPanel(key: const ValueKey('asset-before'), title: gitTr('asset_before'), blob: before, kind: kind, file: widget.file),
      if (after.exists)
        _AssetPanel(key: const ValueKey('asset-after'), title: gitTr('asset_after'), blob: after, kind: kind, file: widget.file),
    ];
    final delta = before.exists && after.exists ? formatSizeDelta(before.size.toInt(), after.size.toInt(), formatBytes) : null;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= assetSideBySideWidth && panels.length == 2;
        return SingleChildScrollView(
          padding: EdgeInsets.all(theme.space(3)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: theme.space(2.5),
            children: [
              if (panels.isEmpty)
                Text(
                  gitTr('asset_nothing'),
                  key: const ValueKey('asset-nothing'),
                  style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.6)),
                )
              else ...[
                if (!before.exists || !after.exists)
                  Text(
                    gitTr(before.exists ? 'asset_only_before' : 'asset_only_after'),
                    key: const ValueKey('asset-only-note'),
                    style: theme.text(
                      size: GhTextSize.x2s,
                      weight: GhWeight.medium,
                      color: before.exists ? theme.dangerText : theme.mintText,
                    ),
                  ),
                if (delta != null)
                  Text(
                    gitTr('asset_size_change', args: {'delta': delta}),
                    key: const ValueKey('asset-delta'),
                    style: theme.text(
                      size: GhTextSize.x2s,
                      weight: GhWeight.medium,
                      mono: true,
                      color: after.size > before.size ? theme.amberText : theme.mintText,
                    ),
                  ),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: theme.space(3),
                    children: [for (final p in panels) Expanded(child: p)],
                  )
                else
                  ...panels,
              ],
            ],
          ),
        );
      },
    );
  }
}

class _AssetPanel extends StatelessWidget {
  const _AssetPanel({super.key, required this.title, required this.blob, required this.kind, required this.file});

  final String title;
  final BlobInfo blob;
  final AssetKind kind;
  final String file;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final bytes = blob.bytes;
    final size = formatBytes(blob.size.toInt());
    final facts = <String>[];
    Widget body;
    String? note;
    if (blob.isLfsPointer) {
      note = gitTr('asset_lfs', args: {'size': size});
      body = _IconBox(icon: GhIcons.hardDrive);
    } else if (bytes == null) {
      note = gitTr('asset_too_large', args: {'size': size, 'limit': formatBytes(25 * 1024 * 1024)});
      body = _IconBox(icon: _iconFor(kind));
    } else {
      facts.add(size);
      switch (kind) {
        case AssetKind.image:
          final dims = readImageSize(bytes);
          if (dims != null && dims.width * dims.height > assetMaxPixels) {
            facts.clear();
            note = gitTr('asset_too_many_pixels', args: {'width': '${dims.width}', 'height': '${dims.height}', 'size': size});
            body = _IconBox(icon: GhIcons.image);
            break;
          }
          if (dims != null) facts.add(gitTr('asset_dims', args: {'w': '${dims.width}', 'h': '${dims.height}'}));
          body = _ImageBox(bytes: bytes, dims: dims);
        case AssetKind.svg:
          if (bytes.length > assetSvgMaxBytes) {
            note = gitTr('asset_svg_skipped');
            body = _IconBox(icon: GhIcons.image);
          } else {
            body = _SvgBox(bytes: bytes);
          }
        case AssetKind.audio:
          final info = readAudioInfo(bytes);
          final duration = info?.duration;
          facts.add(duration != null ? gitTr('asset_duration', args: {'time': formatDuration(duration)}) : gitTr('asset_duration_unknown'));
          if (info?.sampleRate != null) facts.add('${info!.sampleRate} Hz');
          body = _IconBox(icon: GhIcons.music);
        case AssetKind.model:
        case AssetKind.other:
          note = gitTr('asset_no_preview');
          body = _IconBox(icon: _iconFor(kind));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: theme.space(1.5),
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.text(size: GhTextSize.x2s, weight: GhWeight.semibold, color: theme.mutedText(0.8)),
        ),
        body,
        if (facts.isNotEmpty)
          Wrap(
            spacing: theme.space(2),
            runSpacing: theme.space(0.5),
            children: [
              for (final f in facts)
                Text(
                  f,
                  style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.ink),
                ),
            ],
          ),
        if (note != null)
          Text(
            note,
            key: const ValueKey('asset-note'),
            style: theme.text(size: GhTextSize.x2s, color: theme.amberText),
          ),
      ],
    );
  }
}

FaIconData _iconFor(AssetKind kind) => switch (kind) {
  AssetKind.image || AssetKind.svg => GhIcons.image,
  AssetKind.audio => GhIcons.music,
  AssetKind.model => GhIcons.cube,
  AssetKind.other => GhIcons.database,
};

/// A fixed-height frame with the checkerboard that shows transparency.
class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.checker = true});

  final Widget child;
  final bool checker;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final radius = BorderRadius.circular(theme.radiusItem);
    return Container(
      constraints: BoxConstraints(minHeight: theme.space(20), maxHeight: theme.space(56)),
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: theme.line),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: [
            if (checker)
              Positioned.fill(
                child: CustomPaint(
                  key: const ValueKey('asset-checker'),
                  painter: CheckerPainter(light: theme.mutedText(0.16), dark: theme.mutedText(0.06)),
                ),
              ),
            Center(child: child),
          ],
        ),
      ),
    );
  }
}

class _IconBox extends StatelessWidget {
  const _IconBox({required this.icon});

  final FaIconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return _Frame(
      checker: false,
      child: Padding(
        padding: EdgeInsets.all(theme.space(4)),
        child: GhIcon(icon, size: theme.space(8), color: theme.mutedText(0.5)),
      ),
    );
  }
}

class _ImageBox extends StatelessWidget {
  const _ImageBox({required this.bytes, required this.dims});

  final Uint8List bytes;
  final ({int width, int height})? dims;

  /// Decode size that keeps the aspect ratio and never goes above [assetDecodeMaxSide] on the longest side.
  (int?, int?) get _target {
    final d = dims;
    if (d == null) return (assetDecodeMaxSide, null);
    if (d.width <= assetDecodeMaxSide && d.height <= assetDecodeMaxSide) return (null, null);
    return d.width >= d.height ? (assetDecodeMaxSide, null) : (null, assetDecodeMaxSide);
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final (w, h) = _target;
    return _Frame(
      child: Image.memory(
        bytes,
        key: const ValueKey('asset-image'),
        fit: BoxFit.contain,
        cacheWidth: w,
        cacheHeight: h,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => Padding(
          padding: EdgeInsets.all(theme.space(3)),
          child: Text(
            gitTr('asset_decode_failed'),
            style: theme.text(size: GhTextSize.x2s, color: theme.dangerText),
          ),
        ),
      ),
    );
  }
}

class _SvgBox extends StatelessWidget {
  const _SvgBox({required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return _Frame(
      child: Padding(
        padding: EdgeInsets.all(theme.space(2)),
        child: SvgPicture.memory(
          bytes,
          key: const ValueKey('asset-svg'),
          fit: BoxFit.contain,
          height: theme.space(48),
          errorBuilder: (context, error, stack) => Text(
            gitTr('asset_decode_failed'),
            style: theme.text(size: GhTextSize.x2s, color: theme.dangerText),
          ),
        ),
      ),
    );
  }
}

/// Two-tone squares behind a picture, so transparent pixels are visible.
class CheckerPainter extends CustomPainter {
  const CheckerPainter({required this.light, required this.dark, this.cell = 8});

  final Color light;
  final Color dark;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        paint.color = (x + y).isEven ? light : dark;
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
      }
    }
  }

  @override
  bool shouldRepaint(CheckerPainter old) => old.light != light || old.dark != dark || old.cell != cell;
}
