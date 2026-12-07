import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/money.dart';
import '../strings.dart';
import 'receipt_data.dart';

/// Logical width of the receipt. Drawn at pixel ratio 2 it is 576 px, the
/// print area (72 mm) of an 80 mm thermal printer.
const double _logicalWidth = 288;
const double _pixelRatio = 2;
const int receiptPixelWidth = 576;

const _ink = Color(0xFF000000);
const _text = TextStyle(
  fontFamily: 'Tajawal',
  fontWeight: FontWeight.w500,
  fontSize: 15,
  height: 1.6,
  color: _ink,
);

String _dateTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  final mark = d.hour < 12 ? S.am : S.pm;
  return '${d.day} ${S.months[d.month - 1]} ${d.year}  $h:$m $mark';
}

/// The receipt as a widget. Black on white, square, no shadows.
class ReceiptWidget extends StatelessWidget {
  const ReceiptWidget(this.data, {this.logoImage, super.key});

  final ReceiptData data;

  /// The decoded [ReceiptData.logo]. Decoding is async, so the caller does it.
  final ui.Image? logoImage;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final firstName = d.customer.split(' ').first;
    final named = d.customer.isNotEmpty && d.customer != S.rcWalkIn;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: DefaultTextStyle(
        style: _text,
        child: Container(
          width: _logicalWidth,
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (logoImage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SizedBox(
                    height: 64,
                    child: RawImage(image: logoImage, fit: BoxFit.contain),
                  ),
                ),
              _title(d.salonName, 29),
              Text(
                d.phone,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
              ),
              const _Dashes(),
              if (d.showNumber) _row(S.rcNumber, d.number),
              if (d.showNumber && d.replaces != null)
                _row(S.rcReplaces, d.replaces!),
              _row(S.rcDate, _dateTime(d.at)),
              _row(S.rcCustomer, d.customer),
              if (d.bookingRef != null)
                _row(S.rcBooking, d.bookingRef!, ltr: true),
              const _Dashes(),
              for (final l in d.lines)
                _row(l.barber == null ? l.name : '${l.name} (${l.barber})', formatPounds(l.amount)),
              const _Dashes(),
              if (d.discount > 0) _row(S.rcDiscount, formatPounds(d.discount)),
              _row(S.rcTotal, '${formatPounds(d.total)} ${S.rcPound}', bold: true),
              _row('${S.rcPaid} ${d.methodLabel}', formatPounds(d.given)),
              if (d.change > 0) _row(S.rcChange, formatPounds(d.change)),
              if (d.owed > 0) _row(S.rcOwed, formatPounds(d.owed)),
              const _Dashes(),
              _title(named ? '${S.rcWelcomeTo} $firstName' : S.rcWelcome, 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(String s, double size) => Text(
        s,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: 'Lalezar',
          fontSize: size,
          height: 1.4,
          color: _ink,
        ),
      );

  Widget _row(String label, String value, {bool bold = false, bool ltr = false}) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 17) : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: style)),
        const SizedBox(width: 10),
        Text(
          value,
          style: style,
          textDirection: ltr ? TextDirection.ltr : null,
        ),
      ],
    );
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(height: 2, child: CustomPaint(painter: _DashPainter())),
      );
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = _ink
      ..strokeWidth = 1.5;
    for (double x = 0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, 1), Offset(x + 4, 1), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}

/// Draws the receipt off screen and returns it as a PNG, 576 px wide.
/// Needs no window, so it also works in `flutter test`.
Future<Uint8List> receiptPng(ReceiptData d) async {
  // Decode first: Image.memory would decode later than our single paint.
  ui.Image? logo;
  if (d.logo != null) {
    try {
      logo = (await (await ui.instantiateImageCodec(d.logo!)).getNextFrame()).image;
    } catch (_) {
      logo = null; // bad logo bytes: print the receipt without it
    }
  }
  try {
    return await widgetPng(ReceiptWidget(d, logoImage: logo));
  } finally {
    logo?.dispose();
  }
}

/// Draws [child] off screen, [receiptPixelWidth] px wide, and returns it as a
/// PNG. [child] must be 288 logical px wide (the 80 mm paper). The one place
/// that does the off-screen drawing: receipts and printed records use it.
Future<Uint8List> widgetPng(Widget child) async {
  final holder = RenderPositionedBox(alignment: Alignment.topLeft);
  final view = WidgetsBinding.instance.platformDispatcher.implicitView ??
      WidgetsBinding.instance.platformDispatcher.views.first;
  final renderView = RenderView(
    view: view,
    child: holder,
    configuration: ViewConfiguration(
      logicalConstraints: const BoxConstraints(
        minWidth: _logicalWidth,
        maxWidth: _logicalWidth,
        minHeight: 0,
        maxHeight: 20000,
      ),
      devicePixelRatio: _pixelRatio,
    ),
  );
  final pipeline = PipelineOwner()..rootNode = renderView;
  renderView.prepareInitialFrame();

  final owner = BuildOwner(focusManager: FocusManager());
  final root = _OffscreenRoot(
    container: holder,
    child: RepaintBoundary(child: child),
  ).attach(owner);
  pipeline
    ..flushLayout()
    ..flushCompositingBits()
    ..flushPaint();
  owner.finalizeTree();

  final boundary = holder.child! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: _pixelRatio);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();

  // Unmount so nothing of the drawing stays alive.
  _OffscreenRoot(container: holder, child: const SizedBox()).attach(owner, root);
  owner.buildScope(root);
  owner.finalizeTree();
  return bytes!.buffer.asUint8List();
}

/// Puts a widget tree under a render object we own, with no window.
class _OffscreenRoot extends RenderObjectWidget {
  const _OffscreenRoot({required this.container, required this.child});

  final RenderObjectWithChildMixin<RenderBox> container;
  final Widget child;

  @override
  RenderObjectElement createElement() => _OffscreenElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) => container;

  _OffscreenElement attach(BuildOwner owner, [_OffscreenElement? element]) {
    if (element == null) {
      owner.lockState(() {
        element = createElement() as _OffscreenElement;
        element!.assignOwner(owner);
      });
      owner.buildScope(element!, () => element!.mount(null, null));
    } else {
      element.update(this);
    }
    return element!;
  }
}

class _OffscreenElement extends RenderObjectElement with RootElementMixin {
  _OffscreenElement(_OffscreenRoot super.widget);

  Element? _child;

  @override
  _OffscreenRoot get widget => super.widget as _OffscreenRoot;

  @override
  RenderObjectWithChildMixin<RenderBox> get renderObject =>
      super.renderObject as RenderObjectWithChildMixin<RenderBox>;

  @override
  void visitChildren(ElementVisitor visitor) {
    if (_child != null) visitor(_child!);
  }

  @override
  void forgetChild(Element child) {
    _child = null;
    super.forgetChild(child);
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    _child = updateChild(_child, widget.child, null);
  }

  @override
  void update(_OffscreenRoot newWidget) {
    super.update(newWidget);
    _child = updateChild(_child, newWidget.child, null);
  }

  @override
  void insertRenderObjectChild(RenderBox child, Object? slot) {
    renderObject.child = child;
  }

  @override
  void moveRenderObjectChild(RenderBox child, Object? oldSlot, Object? newSlot) {}

  @override
  void removeRenderObjectChild(RenderBox child, Object? slot) {
    renderObject.child = null;
  }
}
