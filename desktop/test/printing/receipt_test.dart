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
        ReceiptLine(name: S.sampleService1, amount: 15000),
        ReceiptLine(name: S.sampleService2, amount: 5000),
      ],
      discount: 2000,
      total: 18000,
      methodLabel: S.sampleMethod,
      given: 20000,
      change: 2000,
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

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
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
    expect(find.text('180 ${S.rcPound}'), findsOneWidget);
    expect(find.text(S.rcOwed), findsNothing);
    expect(find.text(S.rcReplaces), findsNothing);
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
