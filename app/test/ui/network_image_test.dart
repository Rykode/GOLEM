import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/ui/reusables/network_image.dart';

void main() {
  test('decode width rounds up to a bucket and is capped', () {
    expect(ghDecodeWidth(100, 1), 256);
    expect(ghDecodeWidth(300, 1.5), 512);
    expect(ghDecodeWidth(5000, 2), 1920);
  });

  test('decode width is null when the box has no finite size', () {
    expect(ghDecodeWidth(double.infinity, 1), isNull);
    expect(ghDecodeWidth(0, 1), isNull);
  });

  testWidgets('decodes at the box width, grows with it and never shrinks', (tester) async {
    Future<void> pump(double width) => tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: 100, child: const GhNetworkImage('http://localhost/x.png')),
          ),
        ),
      ),
    );
    int? cacheWidth() {
      final provider = tester.widget<Image>(find.byType(Image)).image;
      return provider is ResizeImage ? provider.width : null;
    }

    await pump(300);
    expect(cacheWidth(), 512);
    await pump(700);
    expect(cacheWidth(), 768);
    await pump(200);
    expect(cacheWidth(), 768);
  });

  testWidgets('an infinite width falls back to the layout width', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              height: 100,
              child: GhNetworkImage('http://localhost/y.png', width: double.infinity, height: double.infinity),
            ),
          ),
        ),
      ),
    );
    final provider = tester.widget<Image>(find.byType(Image)).image;
    expect(provider is ResizeImage ? provider.width : null, 512);
  });
}
