import 'package:declaracion_iva/main.dart';
import 'package:declaracion_iva/models/tax_models.dart';
import 'package:declaracion_iva/screens/forma30_tab.dart';
import 'package:declaracion_iva/services/duplicate_validator.dart';
import 'package:declaracion_iva/services/seniat_ocr_service.dart';
import 'package:declaracion_iva/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_VE', null);
  });

  test('Calcula exactamente la Forma 30 de 12/2026 excluyendo factura de otro titular', () {
    final seed = StorageService.buildInitialSeedData();
    final summary = Forma30Summary.calculate(
      periodKey: '12/2026',
      periodInvoices: seed.invoices,
      config: seed.periods['12/2026']!,
    );

    expect(summary.includedInvoicesCount, 5);
    expect(summary.excludedInvoicesCount, 1);
    expect(summary.casilla30, 7883.39);
    expect(SeniatFormat.portalInput(summary.casilla30), '7883,39');
    expect(summary.casilla33, 54834.78);
    expect(SeniatFormat.portalInput(summary.casilla33), '54834,78');
    expect(summary.casilla34, 8773.56);
    expect(summary.casilla35, 62718.17);
    expect(summary.casilla36, 8773.56);
    expect(summary.casilla70, 8773.56);
    expect(summary.casilla20, 983.49);
    expect(summary.casilla39, 9757.05);
  });

  test('Parser OCR extrae montos y RIF de tickets fiscales SENIAT reales', () {
    const farmatodoTicket = '''
SENIAT
RIF J-000202001
FARMATODO, C.A.
RIF/C.I.: V25237858
RAZON SOCIAL: Doniel Alberto Acosta Contreras
FACTURA: 00160247
FECHA: 10-12-2026 HORA: 20:18
BI G16,00% Bs 8.617,29 IVA G16,00% Bs 1.378,77
TOTAL Bs 9.996,06
Z1F0022378
''';

    final parsed = SeniatReceiptParser.parseText(farmatodoTicket);
    expect(parsed.merchantRif, 'J-000202001');
    expect(parsed.buyerIdOrRif, 'V25237858');
    expect(parsed.invoiceNumber, '00160247');
    expect(parsed.controlOrMachine, 'Z1F0022378');
    expect(parsed.taxableBase16, 8617.29);
    expect(parsed.vatAmount16, 1378.77);
    expect(parsed.totalAmount, 9996.06);

    const surakiExento = '''
SENIAT
J-505400738
HIPER SURAKI, C.A.
Cliente: DONIEL ACOSTA
Rif: V25237858 Cod. Afil.: 9999999999
FACTURA: 00035898
FECHA: 13-12-2026
SUBTTL Bs 7.883,39
EXENTO Bs 7.883,39
TOTAL Bs 7.883,39
ZZP0025377
''';

    final parsedEx = SeniatReceiptParser.parseText(surakiExento);
    expect(parsedEx.exemptAmount, 7883.39);
    expect(parsedEx.taxableBase16, 0.00);
    expect(parsedEx.totalAmount, 7883.39);
  });

  test('Detecta automáticamente meses de 28, 29 (bisiesto), 30 y 31 días para Mes Cerrado', () {
    // 28 días (Febrero no bisiesto)
    expect(SeniatFormat.daysInPeriod('02/2026'), 28);
    expect(SeniatFormat.daysInPeriod('02/2027'), 28);
    // 29 días (Febrero bisiesto 2028)
    expect(SeniatFormat.daysInPeriod('02/2028'), 29);
    // 30 días (Abril, Junio, Septiembre, Noviembre)
    expect(SeniatFormat.daysInPeriod('04/2026'), 30);
    expect(SeniatFormat.daysInPeriod('06/2026'), 30);
    expect(SeniatFormat.daysInPeriod('09/2026'), 30);
    expect(SeniatFormat.daysInPeriod('11/2026'), 30);
    // 31 días (Enero, Marzo, Mayo, Julio, Agosto, Octubre, Diciembre)
    expect(SeniatFormat.daysInPeriod('01/2026'), 31);
    expect(SeniatFormat.daysInPeriod('10/2026'), 31);
    expect(SeniatFormat.daysInPeriod('12/2026'), 31);

    // Noviembre 2026 (30 días): abierto el 30/11/2026 a las 18:00, cerrado automáticamente el 01/12/2026 a las 00:01
    const nov2026 = PeriodConfig(periodKey: '11/2026');
    expect(
      nov2026.isEffectivelyClosed(now: DateTime(2026, 11, 30, 18, 0)),
      isFalse,
    );
    expect(
      nov2026.isEffectivelyClosed(now: DateTime(2026, 12, 1, 0, 1)),
      isTrue,
    );

    // Febrero 2026 (28 días): abierto el 28/02/2026, cerrado automáticamente el 01/03/2026
    const feb2026 = PeriodConfig(periodKey: '02/2026');
    expect(
      feb2026.isEffectivelyClosed(now: DateTime(2026, 2, 28, 22, 0)),
      isFalse,
    );
    expect(
      feb2026.isEffectivelyClosed(now: DateTime(2026, 3, 1, 0, 0)),
      isTrue,
    );

    // Diciembre 2026 (31 días): sigue abierto el 30/12/2026 y el 31/12/2026, cierra el 01/01/2027
    const dic2026 = PeriodConfig(periodKey: '12/2026');
    expect(
      dic2026.isEffectivelyClosed(now: DateTime(2026, 12, 30, 23, 59)),
      isFalse,
    );
    expect(
      dic2026.isEffectivelyClosed(now: DateTime(2026, 12, 31, 20, 0)),
      isFalse,
    );
    expect(
      dic2026.isEffectivelyClosed(now: DateTime(2027, 1, 1, 0, 0)),
      isTrue,
    );
  });

  test('Valida y bloquea facturas repetidas por foto, RIF+Factura, Máquina Fiscal y Control', () {
    final seed = StorageService.buildInitialSeedData();
    final pool = [
      ...seed.invoices,
      InvoiceRecord(
        id: 'photo-inv-1',
        date: DateTime(2026, 12, 11),
        invoiceNumber: '000555',
        merchantName: 'TIENDA X',
        totalAmount: 100.0,
        imageSha256: 'abc123sha256hash',
      ),
    ];

    // 1. Misma foto exacta desde galería (SHA-256)
    final samePhoto = InvoiceRecord(
      id: 'new-1',
      date: DateTime(2026, 12, 12),
      invoiceNumber: '',
      merchantName: 'OTRO',
      totalAmount: 50.0,
      imageSha256: 'abc123sha256hash',
    );
    final mPhoto = DuplicateInvoiceValidator.findDuplicate(
      candidate: samePhoto,
      existingInvoices: pool,
    );
    expect(mPhoto?.severity, DuplicateSeverity.exact);

    // 2. Mismo RIF + Nº Factura (aunque cambien ceros a la izquierda: 160247 vs 00160247)
    final sameRifAndNum = InvoiceRecord(
      id: 'new-2',
      date: DateTime(2026, 12, 10),
      invoiceNumber: '160247',
      merchantName: 'Farmatodo',
      merchantRif: 'J000202001',
      totalAmount: 9996.06,
    );
    final mRif = DuplicateInvoiceValidator.findDuplicate(
      candidate: sameRifAndNum,
      existingInvoices: pool,
    );
    expect(mRif?.severity, DuplicateSeverity.exact);

    // 3. Misma Máquina Fiscal (ZZP0013247) pero DISTINTO Nº de factura -> NO es repetida
    final diffTicketSameMachine = InvoiceRecord(
      id: 'new-3',
      date: DateTime(2026, 12, 14),
      invoiceNumber: '00109500',
      controlOrMachine: 'ZZP0013247',
      merchantName: 'HIPER SURAKI, C.A.',
      merchantRif: 'J-505400738',
      totalAmount: 1500.00,
    );
    expect(
      DuplicateInvoiceValidator.findDuplicate(
        candidate: diffTicketSameMachine,
        existingInvoices: pool,
      ),
      isNull,
    );

    // 4. Mismo Nº de Control Serie B (00-006904) -> Exact duplicate
    final sameControlSerieB = InvoiceRecord(
      id: 'new-4',
      date: DateTime(2026, 12, 1),
      invoiceNumber: '',
      controlOrMachine: '00-006904',
      merchantName: 'EK MOTOS',
      merchantRif: 'J-504486329',
      totalAmount: 18569.42,
    );
    final mCtrl = DuplicateInvoiceValidator.findDuplicate(
      candidate: sameControlSerieB,
      existingInvoices: pool,
    );
    expect(mCtrl?.severity, DuplicateSeverity.exact);
  });

  testWidgets('Renderiza Libro de Compras y Simulador Forma 30 Mes Cerrado', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const DeclaradorIvaSeniatApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('Acumulado Forma 30 (12/2026)'), findsOneWidget);
    expect(find.textContaining('31 días'), findsWidgets);
    expect(find.text('5 incluidas • 1 excl.'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.textContaining('EK MOTOS MERIDA'), findsOneWidget);

    await tester.tap(find.text('Declarar SENIAT'));
    await tester.pumpAndSettle();

    expect(find.text('7883,39'), findsWidgets);
    expect(find.text('54834,78'), findsWidgets);

    final formaScrollable = find
        .descendant(
          of: find.byType(Forma30Tab),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(formaScrollable, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('9.757,05'), findsOneWidget);
  });
}
