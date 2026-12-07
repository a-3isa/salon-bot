import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salon_desk/printing/receipt_data.dart';
import 'package:salon_desk/printing/receipt_printer.dart';
import 'package:salon_desk/printing/receipt_widget.dart';
import 'package:salon_desk/strings.dart';

ReceiptData sample({String? replaces}) => ReceiptData(
      salonName: S.sampleSalon,
      phone: '01012345678',
      number: '0012',
      replaces: replaces,
      at: DateTime(2026, 12, 3, 14, 5),
      customer: S.sampleCustomer,
      bookingRef: 'B-102',
      lines: const [
        ReceiptLine(name: S.sampleProduct, amount: 3000),
        ReceiptLine(name: S.sampleService1, amount: 15000, barber: S.sampleBarber),
        ReceiptLine(name: S.sampleService2, amount: 5000, barber: S.sampleBarber),
      ],
      discount: 2000,
      total: 21000,
      methodLabel: S.sampleMethod,
      given: 25000,
      change: 4000,
    );

void main() {
  test('receipt png is 576 wide and not blank', () async {
    final png = await receiptPng(sample());
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    expect(image.width, 576);
    expect(image.height, greaterThan(300));

    final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final px = raw.buffer.asUint8List();
    var dark = 0;
    for (var i = 0; i < px.length; i += 4) {
      if (px[i] < 100) dark++;
    }
    expect(dark, greaterThan(1000));

    // Keep one picture for eyes: RECEIPT_PNG_OUT=path flutter test ...
    final out = Platform.environment['RECEIPT_PNG_OUT'];
    if (out != null) File(out).writeAsBytesSync(png);
  });

  testWidgets(
      'receipt order is number, date, customer, items, discount, total, paid, change',
      (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Center(child: ReceiptWidget(sample())),
      ),
    );

    double top(String text) => tester.getTopLeft(find.textContaining(text)).dy;
    final order = [
      top(S.rcNumber),
      top(S.rcDate),
      top(S.rcCustomer),
      top(S.sampleService1),
      top(S.sampleService2),
      top(S.rcDiscount),
      top(S.rcTotal),
      top('${S.rcPaid} ${S.sampleMethod}'),
      top(S.rcChange),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(order[i], greaterThan(order[i - 1]), reason: 'row $i is not below row ${i - 1}');
    }
    expect(find.text('0012'), findsOneWidget);
    expect(find.text('210 ${S.rcPound}'), findsOneWidget);
    expect(find.text(S.rcOwed), findsNothing);
    expect(find.text(S.rcReplaces), findsNothing);
  });

  testWidgets('with the number turned off, no number and no replaces row',
      (tester) async {
    final s = sample(replaces: '0011');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Center(
          child: ReceiptWidget(
            ReceiptData(
              salonName: s.salonName,
              phone: s.phone,
              number: s.number,
              replaces: s.replaces,
              at: s.at,
              customer: s.customer,
              lines: s.lines,
              total: s.total,
              methodLabel: s.methodLabel,
              given: s.given,
              showNumber: false,
            ),
          ),
        ),
      ),
    );
    expect(find.text(S.rcNumber), findsNothing);
    expect(find.text('0012'), findsNothing);
    expect(find.text(S.rcReplaces), findsNothing);
    expect(find.text('0011'), findsNothing);
    // The rest is still there.
    expect(find.text(S.rcDate), findsOneWidget);
    expect(find.text(S.rcCustomer), findsOneWidget);
  });

  testWidgets('a line with a barber shows him in brackets, a product shows none',
      (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Center(child: ReceiptWidget(sample())),
      ),
    );
    expect(find.text('${S.sampleService1} (${S.sampleBarber})'), findsOneWidget);
    expect(find.text(S.sampleProduct), findsOneWidget);
    expect(find.textContaining('('), findsNWidgets(2));
  });

  group('logo', () {
    Future<Uint8List> solidPng(int w, int h, Color c) async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..color = c,
      );
      final img = await rec.endRecording().toImage(w, h);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
    }

    ReceiptData withLogo(Uint8List? logo) {
      final s = sample();
      return ReceiptData(
        salonName: s.salonName,
        logo: logo,
        phone: s.phone,
        number: s.number,
        at: s.at,
        customer: s.customer,
        lines: s.lines,
        total: s.total,
        methodLabel: s.methodLabel,
        given: s.given,
      );
    }

    Future<(int w, int h, int red)> redCount(Uint8List png) async {
      final image =
          (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
      final px = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
          .buffer
          .asUint8List();
      var red = 0;
      for (var i = 0; i < px.length; i += 4) {
        if (px[i] > 200 && px[i + 1] < 60 && px[i + 2] < 60) red++;
      }
      return (image.width, image.height, red);
    }

    const red = Color(0xFFFF0000);

    test('the logo own pixels are drawn on the receipt', () async {
      final withPng = await receiptPng(withLogo(await solidPng(40, 40, red)));
      final out = Platform.environment['LOGO_PNG_OUT'];
      if (out != null) File(out).writeAsBytesSync(withPng);
      final plain = await redCount(await receiptPng(withLogo(null)));
      final logo = await redCount(
        await receiptPng(withLogo(await solidPng(40, 40, red))),
      );
      expect(plain.$3, 0);
      expect(logo.$3, greaterThan(2000)); // a 64 logical px square at ratio 2
      expect(logo.$2, greaterThan(plain.$2));
    });

    test('a very wide logo stays inside the paper width', () async {
      final r = await redCount(
        await receiptPng(withLogo(await solidPng(2000, 10, red))),
      );
      expect(r.$1, 576);
      expect(r.$3, greaterThan(500));
    });

    test('a very tall logo gets a sensible height', () async {
      final base = await redCount(await receiptPng(withLogo(null)));
      final r = await redCount(
        await receiptPng(withLogo(await solidPng(100, 2000, red))),
      );
      expect(r.$3, greaterThan(100));
      expect(r.$2 - base.$2, lessThan(200));
    });

    test('garbage logo bytes still give a receipt png', () async {
      final png = await receiptPng(
        withLogo(Uint8List.fromList([1, 2, 3, 4, 5])),
      );
      final r = await redCount(png);
      expect(r.$1, 576);
      expect(r.$3, 0);
    });
  });

  testWidgets('replaced receipt shows "بدل إيصال 0011"', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Center(child: ReceiptWidget(sample(replaces: '0011'))),
      ),
    );

    final label = find.text(S.rcReplaces);
    expect(label, findsOneWidget);
    expect(find.text('0011'), findsOneWidget);
    // label and number sit on the same row
    expect(
      tester.getCenter(find.text('0011')).dy,
      closeTo(tester.getCenter(label).dy, 1),
    );
  });

  test('a missing printer returns PrintResult.noPrinter and does not throw',
      () async {
    final png = Uint8List.fromList(await receiptPng(sample()));

    // No printers installed at all.
    final none = WindowsReceiptPrinter(listPrinters: () async => []);
    expect(await none.printers(), isEmpty);
    expect(await none.printPng(png, 'Nope'), PrintResult.noPrinter);

    // The default listing needs the Windows plugin, which a test does not have.
    final plain = WindowsReceiptPrinter();
    expect(await plain.printPng(png, 'Nope'), PrintResult.noPrinter);
  });
}
