import 'package:flutter/material.dart';

import '../strings.dart';
import 'receipt_data.dart';
import 'receipt_printer.dart';
import 'receipt_widget.dart';

/// A small screen to check the printer: pick one, print a sample receipt.
class PrintTestPage extends StatefulWidget {
  const PrintTestPage({super.key, this.printer});

  final ReceiptPrinter? printer;

  @override
  State<PrintTestPage> createState() => _PrintTestPageState();
}

class _PrintTestPageState extends State<PrintTestPage> {
  late final ReceiptPrinter _printer = widget.printer ?? WindowsReceiptPrinter();
  List<String> _names = [];
  String? _selected;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final names = await _printer.printers();
    if (!mounted) return;
    setState(() {
      _names = names;
      if (!names.contains(_selected)) _selected = names.isEmpty ? null : names.first;
    });
  }

  Future<void> _print() async {
    final name = _selected;
    if (name == null) {
      setState(() => _message = S.printNoPrinter);
      return;
    }
    final png = await receiptPng(_sample());
    final result = await _printer.printPng(png, name);
    if (!mounted) return;
    setState(() {
      _message = switch (result) {
        PrintResult.ok => S.printOk,
        PrintResult.noPrinter => S.printNoPrinter,
        PrintResult.failed => S.printFailed,
      };
    });
  }

  ReceiptData _sample() => ReceiptData(
        salonName: S.sampleSalon,
        phone: '01012345678',
        number: '0001',
        at: DateTime.now(),
        customer: S.sampleCustomer,
        lines: const [
          ReceiptLine(name: S.sampleService1, amount: 15000, barber: S.sampleBarber),
          ReceiptLine(name: S.sampleService2, amount: 5000, barber: S.sampleBarber),
        ],
        total: 20000,
        methodLabel: S.sampleMethod,
        given: 20000,
      );

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text(S.printTestTitle)),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(S.printer),
                  const SizedBox(width: 16),
                  if (_names.isEmpty)
                    const Text(S.noPrinters)
                  else
                    DropdownButton<String>(
                      value: _selected,
                      items: [
                        for (final n in _names)
                          DropdownMenuItem(value: n, child: Text(n)),
                      ],
                      onChanged: (v) => setState(() => _selected = v),
                    ),
                  const SizedBox(width: 16),
                  TextButton(onPressed: _refresh, child: const Text(S.refresh)),
                ],
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _print,
                child: const Text(S.printTestButton),
              ),
              if (_message != null) ...[
                const SizedBox(height: 16),
                Text(_message!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
