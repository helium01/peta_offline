import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gunung_indonesia/data/indonesia_mountains.dart';
import 'package:gunung_indonesia/main.dart';
import 'package:gunung_indonesia/models/mountain.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  test('Semua data gunung dan pos memiliki koordinat Indonesia yang valid', () {
    expect(defaultIndonesiaMountains.length, greaterThanOrEqualTo(10));

    for (final mountain in defaultIndonesiaMountains) {
      expect(mountain.latitude, inInclusiveRange(-11.5, 6.5));
      expect(mountain.longitude, inInclusiveRange(95.0, 141.5));
      expect(mountain.trails, isNotEmpty);

      for (final trail in mountain.trails) {
        expect(trail.posts.length, greaterThanOrEqualTo(3));
        expect(trail.posts.first.type, PostType.basecamp);
        expect(trail.posts.last.type, PostType.summit);

        for (final post in trail.posts) {
          expect(post.latitude, inInclusiveRange(-11.5, 6.5));
          expect(post.longitude, inInclusiveRange(95.0, 141.5));
          expect(post.formattedCoordinates, contains(','));
        }
      }
    }
  });

  testWidgets('Aplikasi menampilkan peta, pencarian, dan daftar gunung', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const GunungIndonesiaApp());

    expect(find.text('Cari gunung atau provinsi...'), findsOneWidget);
    expect(find.text('Semua'), findsOneWidget);
    expect(find.text('Jawa'), findsOneWidget);

    await tester.tap(find.byTooltip('Daftar Gunung'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Daftar Gunung'), findsOneWidget);
    expect(find.text('Gunung Kerinci'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Gunung Semeru'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Gunung Semeru'), findsOneWidget);

    await tester.tap(find.text('Gunung Semeru'));
    await tester.pumpAndSettle();

    expect(find.text('Simpan Peta'), findsOneWidget);
    expect(find.text('Buka di Google Maps'), findsOneWidget);

    await tester.tap(find.text('Simpan Peta'));
    await tester.pumpAndSettle();

    expect(find.text('Peta Tersimpan'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.textContaining('Basecamp Ranu Pani'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('Basecamp Ranu Pani'), findsOneWidget);

    await tester.tap(find.byTooltip('Tutup detail'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Peta Tersimpan'));
    await tester.pumpAndSettle();

    expect(find.text('Peta Tersimpan (1)'), findsOneWidget);
  });

  testWidgets('Tab Basecamp, Survival, dan Panduan tampil informatif', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const GunungIndonesiaApp());

    await tester.tap(find.text('Basecamp'));
    await tester.pumpAndSettle();
    expect(find.text('Info & Lokasi Basecamp'), findsOneWidget);
    expect(find.textContaining('Basecamp Kersik Tuo'), findsOneWidget);

    await tester.tap(find.text('Survival'));
    await tester.pumpAndSettle();
    expect(find.text('Survival & Tips Pendakian'), findsOneWidget);
    expect(find.textContaining('Metode S.T.O.P'), findsOneWidget);
    await tester.ensureVisible(find.text('Tips & Trik'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tips & Trik'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Memasang Tenda Dome'), findsOneWidget);
    await tester.tap(find.textContaining('Memasang Tenda Dome'));
    await tester.pumpAndSettle();
    expect(find.text('Langkah-Langkah Praktis:'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Panduan'));
    await tester.pumpAndSettle();
    expect(find.text('Checklist & Info Pendakian'), findsOneWidget);
    expect(find.text('Kesiapan Perlengkapan'), findsOneWidget);

    await tester.tap(find.text('Gear'));
    await tester.pumpAndSettle();
    expect(find.text('Toko & Rekomendasi Gear'), findsOneWidget);
    expect(find.text('Shopee'), findsWidgets);
    expect(find.text('TikTok Shop'), findsWidgets);
  });
}
