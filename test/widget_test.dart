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

  test(
    'Calcula exactamente la Forma 30 de 12/2026 excluyendo factura de otro titular',
    () {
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
    },
  );

  test('Parser Suraki: ignora EFECTIVO/TARJETA y no trunca TOTAL 7.883,39', () {
    const surakiMessy = '''
SENIAT
HIPER SURAKI, C.A.
J-505400738
Cliente: DONIEL ACOSTA
Rif: V25237858
FACTURA: 00035898
FECHA: 13-12-2026
ARROZ TRADICIONAL MAR (E) Bs 798,63
HARINA DE MAIZ BLANCO (E) Bs 817,42
MUSLO DE POLLO (E) Bs 2.542,45
PAN PINITA SURPAN UN (E) Bs 216,18
SALCHICHAS A GRANEL K (E) Bs 3.508,79
SUBTTL Bs 7.883,39
EXENTO Bs 7.883,39
TOTAL Bs 7.883,39
EFECTIVO 1 Bs 3.650,00
TARJETA 1 Bs 4.233,39
Nro. Prod: 5 Nro. Items: 4,43
ZZP0025377
''';
    final p = SeniatReceiptParser.parseText(surakiMessy);
    expect(p.totalAmount, 7883.39);
    expect(p.exemptAmount, 7883.39);
    expect(p.taxableBase16, 0);
    expect(p.vatAmount16, 0);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('EFECTIVO')),
      isFalse,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('NRO')),
      isFalse,
    );
    expect(p.lineItems.length, greaterThanOrEqualTo(4));
    expect(
      p.lineItems.fold<double>(0, (a, b) => a + b.amount),
      closeTo(7883.39, 0.5),
    );
  });

  test(
    'Factura guardada con EXENTO truncado se repara a TOTAL para casilla 30',
    () {
      final bad = InvoiceRecord(
        id: 'bad-suraki',
        date: DateTime(2026, 12, 13),
        invoiceNumber: '00035898',
        merchantName: 'HIPER SURAKI, C.A.',
        merchantRif: 'J-505400738',
        buyerName: 'DONIEL ACOSTA',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 3852.28,
        taxableBase16: 0,
        vatAmount16: 0,
        totalAmount: 7883.39,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
      );
      final fixed = bad.repairedFiscalAmounts();
      expect(fixed.exemptAmount, 7883.39);
      expect(fixed.totalAmount, 7883.39);

      final summary = Forma30Summary.calculate(
        periodKey: '12/2026',
        periodInvoices: [bad],
        config: const PeriodConfig(periodKey: '12/2026'),
      );
      expect(summary.casilla30, 7883.39);
    },
  );

  test(
    'Parser Suraki 15/12: cierra exento, número y artículos del ticket mixto',
    () {
      const ticket = '''
SENIAT
J-585499738
HIPER SURAKI, C.A.
LOCAL N° 1 SECTOR V
AV LAS AMERICAS
CLIENTE: DONIEL ACOSTA
RIF: V25237858
FACTURA: 99836428
FECHA: 15-12-2026
HORA: 19:05
810386 BOLSA MP (5,18 15,25) (G)
Bs 84,58
CAFE MOLIDO FRONTERA 180GR (E)
Bs 1.334,74
CARNE DE SEGUNDA (E)
Bs 2.943,89
x Bs 7.142,18
HARINA DE MAIZ BLANCO (E)
8,41 x Bs 97,18
Bs 817,31
JAMON DE ESPALDA DON
AMANDO KG (E) Bs 2.928,29
PAPEL HIGIENICO ROLLO (G)
Bs 178,55
SUBTTL Bs 8.287,36
BI G (16.00%) Bs 263,13
IVA G (16.00%) Bs 42,10
EXENTO Bs 8.824,23
TOTAL Bs 8.329,46
''';
      final p = SeniatReceiptParser.parseText(ticket);
      expect(p.merchantName.toUpperCase(), contains('SURAKI'));
      expect(p.merchantName.toUpperCase(), isNot(contains('LOCAL')));
      expect(p.invoiceNumber, '00036428');
      expect(p.buyerName.toUpperCase(), contains('DONIEL'));
      expect(p.date.day, 15);
      expect(p.date.month, 12);
      expect(p.exemptAmount, 8024.23);
      expect(p.taxableBase16, 263.13);
      expect(p.vatAmount16, 42.10);
      expect(p.totalAmount, 8329.46);
      expect(
        p.lineItems.any((e) => e.description.toUpperCase().contains('AMANDO')),
        isFalse,
      );
      expect(
        p.lineItems.any((e) {
          final letters = e.description
              .replaceAll(RegExp(r'[^A-Za-z]'), '')
              .toUpperCase();
          return letters == 'X' || letters == 'XBS';
        }),
        isFalse,
      );

      final bolsa = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('BOLSA'),
      );
      expect(bolsa.amount, 84.58);
      expect(bolsa.taxCode, 'G');
      final carne = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('CARNE'),
      );
      expect(carne.amount, 2943.89);
      expect(carne.taxCode, 'E');
      expect(
        RegExp(r'\bBs\b', caseSensitive: false).hasMatch(carne.description),
        isFalse,
      );
      final harina = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('HARINA'),
      );
      expect(harina.amount, 817.31);
      expect(harina.taxCode, 'E');
      final jamon = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('JAMON'),
      );
      expect(jamon.description.toUpperCase(), contains('ESPALDA'));
      expect(jamon.amount, 2928.29);
      expect(jamon.taxCode, 'E');
      final papel = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('PAPEL'),
      );
      expect(papel.amount, 178.55);
      expect(papel.taxCode, 'G');
      expect(
        p.lineItems
            .where((e) => e.taxCode == 'G')
            .fold<double>(0, (a, b) => a + b.amount),
        closeTo(263.13, 0.02),
      );
      expect(
        p.lineItems
            .where((e) => e.taxCode == 'E')
            .fold<double>(0, (a, b) => a + b.amount),
        closeTo(8024.23, 0.02),
      );

      final saved = InvoiceRecord(
        id: 'suraki-1512',
        date: DateTime(2026, 12, 15, 19, 5),
        invoiceNumber: '99836428',
        merchantName: 'LOCAL N° 1 SECTOR V',
        merchantRif: 'J-585499738',
        buyerName: 'DANIEL ACOSTA',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 8824.23,
        taxableBase16: 263.13,
        vatAmount16: 42.10,
        totalAmount: 8329.46,
        lineItems: const [
          InvoiceLineItem(
            description: 'BOLSA MP ( , K',
            quantity: 1,
            unitPrice: 5.18,
            amount: 15.25,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'CARNE DE SEGUNDA Bs',
            amount: 2943.89,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'xBs',
            quantity: 1,
            unitPrice: 8.41,
            amount: 7142.18,
          ),
          InvoiceLineItem(
            description: 'AMANDO KG Bs',
            amount: 2928.29,
            taxCode: 'E',
          ),
        ],
      );
      final withoutText = SeniatReceiptParser.repairStoredInvoice(saved);
      expect(withoutText.exemptAmount, 8024.23);
      expect(withoutText.invoiceNumber, '00036428');
      expect(withoutText.taxableBase16, 263.13);
      expect(withoutText.vatAmount16, 42.10);
      expect(withoutText.totalAmount, 8329.46);
      expect(withoutText.buyerName, 'DANIEL ACOSTA');
      expect(
        withoutText.lineItems.any((e) => e.description.toUpperCase() == 'XBS'),
        isFalse,
      );
      expect(
        withoutText.lineItems.any(
          (e) => e.description.toUpperCase().contains('CARNE'),
        ),
        isTrue,
      );

      final withText = SeniatReceiptParser.repairStoredInvoice(
        saved.copyWith(rawOcrText: ticket),
      );
      expect(withText.merchantName.toUpperCase(), contains('SURAKI'));
      expect(withText.exemptAmount, 8024.23);
      expect(withText.invoiceNumber, '00036428');
      expect(
        withText.lineItems
            .firstWhere((e) => e.description.toUpperCase().contains('BOLSA'))
            .amount,
        84.58,
      );
      expect(
        withText.lineItems.any(
          (e) => e.description.toUpperCase().contains('JAMON'),
        ),
        isTrue,
      );

      final osoleNumber = InvoiceRecord(
        id: 'osole-nines',
        date: DateTime(2026, 12, 16),
        invoiceNumber: '99997935',
        merchantName: 'OSOLE MIO RESTAURANTE, C.A.',
        exemptAmount: 0,
        taxableBase16: 133023.01,
        vatAmount16: 21283.68,
        totalAmount: 154306.69,
      ).repairedFiscalAmounts();
      expect(osoleNumber.invoiceNumber, '00007035');
      expect(osoleNumber.exemptAmount, 0);
    },
  );

  test(
    'Artículos semilla coinciden con el ticket y la Forma 30 no se mueve',
    () {
      final seed = StorageService.buildInitialSeedData();
      final fran = seed.invoices.firstWhere(
        (e) => e.id.endsWith('francistech'),
      );
      expect(fran.lineItems.map((e) => e.amount).toList(), [18384.67, 7046.92]);
      expect(fran.taxableBase16, 25431.59);
      expect(fran.vatAmount16, 4069.05);
      expect(fran.totalAmount, 29500.64);

      final farma = seed.invoices.firstWhere((e) => e.id.endsWith('farmatodo'));
      expect(farma.lineItems.length, 8);
      expect(
        farma.lineItems.first.description.toUpperCase(),
        contains('COCOSETTE'),
      );
      expect(farma.taxableBase16, 8617.29);
      expect(
        farma.lineItems.fold<double>(0, (a, b) => a + b.amount),
        closeTo(8617.30, 0.001),
      );

      final exento = seed.invoices.firstWhere(
        (e) => e.id.endsWith('suraki-exento'),
      );
      expect(exento.exemptAmount, 7883.39);
      expect(exento.lineItems.length, 5);
      expect(
        exento.lineItems.any((e) => e.description.contains('Arroz')),
        isTrue,
      );

      final stale = fran.copyWith(
        lineItems: const [
          InvoiceLineItem(
            description: 'Mouse pad 80x40',
            amount: 4500,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Carcasa para disco duro MHB201',
            amount: 20931.59,
            taxCode: 'G',
          ),
        ],
      );
      final refreshed = StorageService.refreshStoredInvoice(
        stale,
        seedById: {for (final invoice in seed.invoices) invoice.id: invoice},
      );
      expect(refreshed.lineItems.first.amount, 18384.67);
      expect(refreshed.lineItems.last.amount, 7046.92);
      expect(refreshed.taxableBase16, 25431.59);
    },
  );

  test('Parser factura Serie B EK Motos: ignora el ticket de atrás', () {
    const mixed = '''
SENIAT
HIPER SURAKI, C.A.
J-585408738
LOCAL N 1 SECTOR V
AV LAS AMERICAS
Documento
Cliente Documento
FACTURA: 816223
Domicilio HIPER SURAKI
EK MOTOS MERIDA, C.A.
RIF: J-504486329
Cliente: DONIEL ALBERTO ACOSTA CONTRERAS
C.I.: V-25237858
Domicilio Fiscal: Av. 17 Local Nro. 6-73 Sector San Isidro El Vigia, Edo. Merida Telf. (0424) 752.16.10
DESCRIPCION
MANILLA DERECHA C/BOMBA DELAN OWEN II
CANT.
1
PRECIO U.
16.008,12
TOTAL Bs.
16.008,12
Fecha 01/12/2026
FACTURA
SERIE "B"
Nº 003004
CONTROL N°
00-006904
Base Exenta 0,00
Base IGTF: 0,00
IGTF 3% 0,00
Base Imponible 16.008,12
I.V.A. 16% 2.561,30
Subtotal 16.008,12
Total Operación 18.569,42
del 26/10/2011 REGION LOS ANDES 00-006904
''';
    final p = SeniatReceiptParser.parseText(mixed);
    expect(p.merchantName.toUpperCase(), contains('EK MOTOS'));
    expect(p.merchantName.toUpperCase(), isNot(contains('SURAKI')));
    expect(p.merchantName.toUpperCase(), isNot(contains('DOMICILIO')));
    expect(p.merchantRif.replaceAll('-', ''), contains('504486329'));
    expect(p.invoiceNumber, '003004');
    expect(p.controlOrMachine, '00-006904');
    expect(p.buyerName.toUpperCase(), contains('DONIEL'));
    expect(p.buyerName.toUpperCase(), contains('ACOSTA'));
    expect(p.buyerName.toUpperCase(), isNot(contains('DOCUM')));
    expect(
      p.buyerIdOrRif.replaceAll(RegExp(r'[^0-9]'), ''),
      contains('25237858'),
    );
    expect(p.date.day, 1);
    expect(p.date.month, 12);
    expect(p.date.year, 2026);
    expect(p.exemptAmount, 0);
    expect(p.taxableBase16, 16008.12);
    expect(p.vatAmount16, 2561.30);
    expect(p.totalAmount, 18569.42);
    expect(p.lineItems, isNotEmpty);
    expect(
      p.lineItems.every((e) => e.description.toUpperCase().contains('MANILLA')),
      isTrue,
    );
    expect(p.lineItems.first.amount, 16008.12);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('IGTF')),
      isFalse,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('VIGIA')),
      isFalse,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('REGION')),
      isFalse,
    );
  });

  test('Parser Serie B EK Motos: el margen del talonario no es la factura', () {
    const margen = '''
GRAFICAS FORMAS MERCANTIL C.A. RIF: J-31531235-2
CONTROL DESDE EL N° 00-006909 HASTA EL N° 00-007099
FACTURA SERIE "B" DESDE EL N° 003001 HASTA EL N° 003150
Fecha de Emisión 23/11/2026 ESTE DOCUMENTO VA SIN TACHADURA
ekmotosmerida@gmail.com
Domicilio Fiscal: Av. 17 El Vigia Edo. Merida
EK MOTOS MERIDA, C.A.
RIF: J-504486329
Cliente: DONIEL ALBERTO ACOSTA CONTRERAS
C.I.: V-25237858
DESCRIPCION
MANILLA DERECHA C/BOMBA DELAN OWEN II
CANT.
1
PRECIO U.
16.008,12
TOTAL Bs.
16.008,12
Fecha 01/12/2026
FACTURA
SERIE "B"
Nº 003004
CONTROL N°
00-006904
Base Exenta 0,00
Base IGTF: 0,00
Base Imponible 16.008,12
I.V.A. 16% 2.561,30
Total Operación 18.569,42
''';
    final p = SeniatReceiptParser.parseText(margen);
    expect(p.merchantName.toUpperCase(), contains('EK MOTOS'));
    expect(p.merchantName.toUpperCase(), isNot(contains('GRAFIC')));
    expect(p.merchantName.toUpperCase(), isNot(contains('@')));
    expect(p.merchantRif.replaceAll('-', ''), contains('504486329'));
    expect(
      p.merchantRif.replaceAll(RegExp(r'[^0-9]'), ''),
      isNot(contains('31531235')),
    );
    expect(p.invoiceNumber, '003004');
    expect(p.controlOrMachine, '00-006904');
    expect(p.date.day, 1);
    expect(p.date.month, 12);
    expect(p.date.year, 2026);
    expect(p.buyerName.toUpperCase(), contains('DONIEL'));
    expect(p.exemptAmount, 0);
    expect(p.taxableBase16, 16008.12);
    expect(p.vatAmount16, 2561.30);
    expect(p.totalAmount, 18569.42);
    expect(p.lineItems, isNotEmpty);
    expect(p.lineItems.first.description.toUpperCase(), contains('MANILLA'));
    expect(p.lineItems.first.amount, 16008.12);
  });

  test('Comercio guardado como teléfono se vuelve a leer', () {
    const ticket = '''
HIPER SURAKI, C.A.
J-585499738
Telefono: 0414-8412849
FACTURA: 00036428
TOTAL 8.329,46
''';
    final saved = InvoiceRecord(
      id: 'suraki-phone',
      date: DateTime(2026, 12, 15),
      invoiceNumber: '00036428',
      merchantName: 'Telefon0: 84128?49558',
      merchantRif: 'J-585499738',
      exemptAmount: 8024.23,
      taxableBase16: 263.13,
      vatAmount16: 42.10,
      totalAmount: 8329.46,
      rawOcrText: ticket,
      lineItems: const [
        InvoiceLineItem(description: 'BOLSA MP', amount: 84.58, taxCode: 'G'),
      ],
    );
    final fixed = SeniatReceiptParser.repairStoredInvoice(saved);
    expect(fixed.merchantName.toUpperCase(), contains('SURAKI'));
    expect(fixed.exemptAmount, 8024.23);
    expect(fixed.invoiceNumber, '00036428');
  });

  test('Parser forma libre Top\'s: vendedor, bolívares y tres servicios', () {
    const formaLibre = '''
FACTURA
Odexser Alexander Dávila Top's
AUDIOVISUALES
Rif: V-12349960-0
Domicilio Fiscal: Calle Ayacucho, Vda Lourdes Casa N° 8 Sector Centro Ejido Mérida
Zona Postal 5111 Telf: 0414-747.79.85
FACTURA N° 000005
N° CONTROL 00-000005
Fecha de Emisión: 16 / 12 / 2026
N° RIF/C.I. o Pasaporte N° J-090003448
Nombre y Apellido o Razón Social del Comprador: CA Cervecería Regional
Cant. DESCRIPCION / EXENTO GRAVADO. Precio Venta Unitario TOTAL
1 Montaje de Sonido 241.146,11 241.146,11
-2 Bajos RCF y 2 Line array
HDL20 (cables y operación)
1 Montaje de Pantalla Led 241.146,11 241.146,11
P391 (estructura y operador)
1 Transporte y logística de Producción 241.146,11 241.146,11
Según lo previsto en el Art 25 de la ley
del IVA se expresan los montos de la FAC.
en \$ calculados a la tasa BCV (939,75)
a la fecha del 16-12-2026
Subtotal USD: 769,82
IVA% USD: 123,17
Valor total USD: 893
Monto Total Exento o Exonerado
Base Imponible Según Alícuota 16% 723.438,34
Monto Total del Impuesto Según Alícuota 16% 115.750,00
MONTO TOTAL DE LA VENTA 839.188,34
Impresor: IMPRESOS LUZ MARY C.A., RIF: J-29577877-5
TOTAL NÚMERO DE FACTURA desde el N° 00-000001 hasta 00-000050
TOTAL NÚMERO DE CONTROL desde el N° 00-000001 hasta 00-000050
Fecha de la Elaboración 24-11-2026
''';
    final p = SeniatReceiptParser.parseText(formaLibre);
    expect(p.merchantName.toUpperCase(), contains('ODEXSER'));
    expect(p.merchantName.toUpperCase(), contains('AUDIOVISUALES'));
    expect(p.merchantName.toUpperCase(), isNot(contains('LUZ MARY')));
    expect(
      p.merchantRif.replaceAll(RegExp(r'[^0-9]'), ''),
      contains('12349960'),
    );
    expect(p.invoiceNumber, '000005');
    expect(p.controlOrMachine, '00-000005');
    expect(p.buyerName.toUpperCase(), contains('CERVEC'));
    expect(
      p.buyerIdOrRif.replaceAll(RegExp(r'[^0-9]'), ''),
      contains('090003448'),
    );
    expect(p.date.year, 2026);
    expect(p.date.month, 12);
    expect(p.date.day, 16);
    expect(p.exemptAmount, 0);
    expect(p.taxableBase16, 723438.34);
    expect(p.vatAmount16, 115750.00);
    expect(p.totalAmount, 839188.34);
    expect(p.lineItems.length, 3);
    expect(p.lineItems.every((e) => e.amount == 241146.11), isTrue);
    expect(p.lineItems.every((e) => e.taxCode == 'G'), isTrue);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('SONIDO')),
      isTrue,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('PANTALLA')),
      isTrue,
    );
    expect(
      p.lineItems.any(
        (e) => e.description.toUpperCase().contains('TRANSPORTE'),
      ),
      isTrue,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('RCF')),
      isTrue,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('USD')),
      isFalse,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('BCV')),
      isFalse,
    );
  });

  test('Parser Suraki EXENTO OCR truncado: casilla 30 = TOTAL 7.883,39', () {
    // Fallo real: EXENTO quedó en 3.852,28 y BI/IVA en 0; debía ser todo exento 7.883,39
    const truncatedExempt = '''
SENIAT
HIPER SURAKI, C.A.
J-505400738
Cliente: DONIEL ACOSTA
Rif: V25237858
FACTURA: 00035898
FECHA: 13-12-2026
ARROZ TRADICIONAL MAR (E) Bs 798,63
HARINA DE MAIZ BLANCO (E) Bs 817,42
MUSLO DE POLLO (E) Bs 2.236,23
SUBTTL Bs 7.883,39
EXENTO Bs 3.852,28
TOTAL Bs 7.883,39
ZZP0025377
''';
    final p = SeniatReceiptParser.parseText(truncatedExempt);
    expect(p.totalAmount, 7883.39);
    expect(p.exemptAmount, 7883.39);
    expect(p.taxableBase16, 0);
    expect(p.vatAmount16, 0);
  });

  test('Parser Suraki BI(G)+IVA: llena casillas 33/34 y exento residual', () {
    const surakiGravado = '''
SENIAT
HIPER SURAKI, C.A.
J-505400738
Cliente: DONIEL ACOSTA
Rif: V25237858
FACTURA: 00108981
FECHA: 13-12-2026
JAMON ESTANDAR VILLA JULIA (G)
1,000 KG x 4.617,29     4.617,29 G
QUESO BLANCO PASTEURIZADO (E)
186,16
BI(G) Bs 4.617,29
IVA G (16.00%) Bs 738,77
EXENTO Bs 186,16
TOTAL Bs 5.542,22
ZZP0013247
''';
    final p = SeniatReceiptParser.parseText(surakiGravado);
    expect(p.taxableBase16, 4617.29);
    expect(p.vatAmount16, 738.77);
    expect(p.exemptAmount, 186.16);
    expect(p.totalAmount, 5542.22);
    expect(p.invoiceNumber, '00108981');
    expect(p.lineItems.length, greaterThanOrEqualTo(1));
  });

  test('Parser no toma alícuota 16% OCR como BI/IVA (ticket tech)', () {
    // Fallo real: OCR leyó "(16.00%)" como 16,90 / 16,99 y total 33,89
    const garbledRates = '''
SENIAT
SERVICIOS TECNOLOGICOS FRANCISCO JOSE GONZALEZ PEREZ
RIF: V-189668836
Doniel Acosta
V-25237858
FACTURA: 00001234
FECHA: 02-12-2026
01/MOUSE PAD SURTIDO SIN MI Bs 18.384,67
01/case Carcasa para disco d Bs 7.046,92
SUBTTL Bs 25.431,59
BI G (16,90%) Bs 25.431,59
IVA G (16,99%) Bs 4.069,05
TOTAL Bs 29.500,64
''';
    final p = SeniatReceiptParser.parseText(garbledRates);
    expect(p.taxableBase16, 25431.59);
    expect(p.vatAmount16, 4069.05);
    expect(p.totalAmount, 29500.64);
    expect(p.taxableBase16, isNot(closeTo(16.9, 1)));
    expect(p.vatAmount16, isNot(closeTo(16.99, 1)));
    expect(p.lineItems.length, 2);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('MOUSE')),
      isTrue,
    );
    expect(p.date.day, 2);
    expect(p.date.month, 12);
    expect(p.date.year, 2026);
  });

  test('Parser Francistech: FACTURA en 2 columnas + BI como BL + pagos', () {
    // Layout real: FACTURA: a la izq, 00001705 a la der (ML Kit en líneas distintas)
    const splitFactura = '''
SENIAT
SERVICIOS TECNOLOGICOS FRANCISTECH
RIF V-189668836
RIF/C.I.: V25237858
R.S.: Doniel Acosta
FACTURA:
FECHA: 02-12-2026 HORA: 16:55
00001705
01/MOUSE PAD SURTIDO sin rgb 80X40X0.4 (G) Bs 18.384,67
01/case Carcasa Para disco duro MHB201 (G) Bs 7.046,92
SUBTTL Bs 25.431,59
BL G (16,00%) Bs 25.431,59
IVA G (16,00%) Bs 4.069,05
TRAN. BANCARIA Bs 11.800,21
CREDITO Bs 17.700,43
TOTAL Bs 29.500,64
ZZP0009170
''';
    final p = SeniatReceiptParser.parseText(splitFactura);
    expect(p.invoiceNumber, '00001705');
    expect(p.controlOrMachine.toUpperCase(), 'ZZP0009170');
    expect(p.taxableBase16, 25431.59);
    expect(p.vatAmount16, 4069.05);
    expect(p.totalAmount, 29500.64);
    expect(p.date.day, 2);
    expect(p.lineItems.length, 2);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('CREDITO')),
      isFalse,
    );
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('BANCARIA')),
      isFalse,
    );
  });

  test('Parser Francistech: FACTURA y número en la misma línea fusionada', () {
    const merged = '''
FACTURA: 00001705
FECHA: 02-12-2026
SUBTTL Bs 25.431,59
BI G (16,00%) Bs 25.431,59
IVA G (16,00%) Bs 4.069,05
TOTAL Bs 29.500,64
''';
    final p = SeniatReceiptParser.parseText(merged);
    expect(p.invoiceNumber, '00001705');
    expect(p.taxableBase16, 25431.59);
    expect(p.vatAmount16, 4069.05);
    expect(p.totalAmount, 29500.64);
  });

  test('Parser Suraki solo TOTAL OCR: desglosa BI/IVA al 16%', () {
    const soloTotal = '''
SENIAT
HIPER SURAKI, C.A.
J-505400738
Cliente: DONIEL ACOSTA
Rif: V25237858
FECHA: 13-12-2026
TOTAL Bs 5.542,22
ZZP0013247
''';
    final p = SeniatReceiptParser.parseText(soloTotal);
    expect(p.totalAmount, 5542.22);
    expect(p.taxableBase16, closeTo(5542.22 / 1.16, 0.02));
    expect(p.vatAmount16, closeTo(5542.22 - (5542.22 / 1.16), 0.02));
    expect(p.taxableBase16 + p.vatAmount16, closeTo(5542.22, 0.02));
  });

  test('Parser Suraki OCR truncado: corrige 883,39 usando ítems reales', () {
    const truncated = '''
HIPER SURAKI, C.A.
FACTURA: 00035898
FECHA: 13-12-2026
ARROZ TRADICIONAL MAR (E)
Bs 798,63
HARINA DE MAIZ BLANCO (E)
Bs 817,42
MUSLO DE POLLO (E)
Bs 2.542,45
PAN PINITA SURPAN UN (E)
Bs 216,18
SALCHICHAS A GRANEL K (E)
Bs 3.508,79
SUBTTL Bs 883,39
EXENTO Bs 883,39
TOTAL Bs 883,39
EFECTIVO 1
Bs 3.650,00
TARJETA 1
Bs 4.233,39
Nro. Prod: 5 Nro. Items: 4,43
''';
    final p = SeniatReceiptParser.parseText(truncated);
    expect(p.totalAmount, greaterThan(7000));
    expect(p.exemptAmount, greaterThan(7000));
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('EFECTIVO')),
      isFalse,
    );
    expect(p.lineItems.length, 5);
  });

  test('Parser Farmatodo: comercio correcto + 8 artículos con precios', () {
    const farmatodo = '''
SENIAT
RIF J-000202001
FARMATODO, C.A.
Av Los Guayabitos, CC Expreso Baruta
CAJA 05 Tienda: 2319
RIF/C.I.: V25237858
RAZON SOCIAL: Doniel Alberto Acosta Contreras
FACTURA: 00160247
FECHA: 10-12-2026 HORA: 20:18
111022213 GAL COCOSETTE MAXI 50GR (G) Bs 790,52
111025699 GAL SUSY MAXI 50GR (G) Bs 790,52
115005451 BOLSA DE CLIENTE (G) Bs 30,22
115372470 Toallas Humedas Mimlot Aloe (G) Bs 3.539,66
115811532 Galleta Oreo Americano 48Gr (G) Bs 613,79
115812543 Galleta Oreo Chocolate 48Gr (G) Bs 669,83
116711630 Bolsa De Regalo De Navidad (G) Bs 755,17
116745661 Chocolate Bolero Cru 2x (G) Bs 1.427,59
BI G16,00% Bs 8.617,29 IVA G16,00% Bs 1.378,77
Biopago Bs 9.996,06
TOTAL Bs 9.996,06
Z1F0022378
''';
    final p = SeniatReceiptParser.parseText(farmatodo);
    expect(p.merchantName.toUpperCase(), contains('FARMATODO'));
    expect(p.merchantName.toUpperCase(), isNot(contains('RAZON SOCIAL')));
    expect(p.buyerName.toUpperCase(), contains('DONIEL'));
    expect(p.invoiceNumber, '00160247');
    expect(p.taxableBase16, 8617.29);
    expect(p.vatAmount16, 1378.77);
    expect(p.totalAmount, 9996.06);
    expect(p.lineItems.length, 8);
    expect(p.lineItems.first.amount, 790.52);
    expect(p.lineItems.first.taxCode, 'G');
  });

  test('Parser Farmatodo OCR deforma BI→IUA y no lo trata como artículo', () {
    // Réplica del fallo en cámara: "BI G16%" → "Bs IUA G %" y montos en 0
    const garbled = '''
SENIAT
RIF J-000202001
FARMATODO, C.A.
RIF/C.I.: V25237858
RAZON SOCIAL: Doniel Alberto Acosta Contreras
FACTURA: 00160247
FECHA: 10-12-2026
111022213 GAL COCOSETTE MAXI 50GR (G) Bs 790,52
111025699 GAL SUSY MAXI 50GR (G) Bs 790,52
115005451 BOLSA DE CLIENTE (G) Bs 30,22
115372470 Toallas Humedas Mimlot Aloe (G) Bs 3.539,66
115811532 Galleta Oreo Americano 48Gr (G) Bs 613,79
115812543 Galleta Oreo Chocolate 48Gr (G) Bs 669,83
116711630 Bolsa De Regalo De Navidad (G) Bs 755,17
116745661 Chocolate Bolero Cru 2x (G) Bs 1.427,59
Bs IUA G %
8.617,29
1.378,77
Biopago
9.996,06
TOTAL
9.996,06
Z1F0022378
''';
    final p = SeniatReceiptParser.parseText(garbled);
    expect(p.taxableBase16, 8617.29);
    expect(p.vatAmount16, 1378.77);
    expect(p.totalAmount, 9996.06);
    expect(
      p.lineItems.any((e) => e.description.toUpperCase().contains('IUA')),
      isFalse,
    );
    expect(p.lineItems.length, 8);
    expect(p.merchantName.toUpperCase(), contains('FARMATODO'));
  });

  test('Parser Farmatodo con monto en línea siguiente (como ML Kit)', () {
    const split = '''
SENIAT
RIF J-000202001
RAZON SOCIAL: Doniel Alberto Acosta Contreras
FARMATODO, C.A.
FACTURA: 00160247
FECHA: 10-12-2026
111022213 GAL COCOSETTE MAXI 50GR (G)
Bs 790,52
111025699 GAL SUSY MAXI 50GR (G)
Bs 790,52
BI G16,00% Bs 1.581,04 IVA G16,00% Bs 252,97
TOTAL Bs 1.834,01
Z1F0022378
''';
    final p = SeniatReceiptParser.parseText(split);
    expect(p.merchantName.toUpperCase(), contains('FARMATODO'));
    expect(p.lineItems.length, greaterThanOrEqualTo(2));
    expect(p.lineItems[0].description.toUpperCase(), contains('COCOSETTE'));
    expect(p.lineItems[0].amount, 790.52);
  });

  test(
    'Parser OCR tolera texto ruidoso de cámara (espacios y TOTAL no al inicio)',
    () {
      const noisy = '''
SENIAT
FARMATODO, C.A.
RIF J-000202001
RIF/C.I.: V25237858
FACTURA: 00160247
FECHA: 10-12-2026
producto uno 1.200,00 G
* TOTAL A PAGAR Bs 9.996,06
BI G16,00% Bs 8.617,29 IVA G16,00% Bs 1.378,77
Z1F0022378
''';
      final parsed = SeniatReceiptParser.parseText(noisy);
      expect(parsed.totalAmount, 9996.06);
      expect(parsed.taxableBase16, 8617.29);
      expect(parsed.vatAmount16, 1378.77);
      expect(parsed.invoiceNumber, '00160247');
    },
  );

  test('Parser OCR extrae artículos con precios del ticket', () {
    const ticketConItems = '''
SENIAT
RIF J-505400738
HIPER SURAKI, C.A.
Cliente: DONIEL ACOSTA
Rif: V25237858
FACTURA: 00108981
FECHA: 05-12-2026
JAMON ESTANDAR VILLA JULIA
1,000 KG x 4.777,78     4.777,78 G
QUESO BLANCO PASTEURIZADO (E)
2.150,00
TOTAL Bs 6.927,78
ZZP0013247
''';
    final parsed = SeniatReceiptParser.parseText(ticketConItems);
    expect(parsed.lineItems.length, greaterThanOrEqualTo(1));
    expect(
      parsed.lineItems.any(
        (e) => e.description.toUpperCase().contains('JAMON'),
      ),
      isTrue,
    );
    expect(parsed.lineItems.first.amount, greaterThan(0));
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

  test(
    'Parser Osole Mio: cantidades, descripciones y pie fiscal del ticket',
    () {
      const ticket = '''
SENIAT
J-508141946
OSOLE MIO RESTAURANTE, C.A.
AV 3 INDEPENDENCIA ENTRE CALLES 26 Y 27
CASA NRO 26-50 SECTOR CENTRO MERIDA
EDO. MERIDA ZONA POSTAL 5101
RIF/CI:V14488521
RAZON SOCIAL:CINDY AVILA
Direccion: MERIDA, EJIDO
Telefono: 04247189640
FACTURA:
FACTURA 00007035
FECHA: 16-12-2026 HORA: 17:28
6x Bs 12.141,70
PLAT41
PLATO POLLO MOCTEZUMA (G) Bs 72.850,20
CERV08
TOBO DE CERVEZA POLAR NEGRA.
.... (G) Bs 8.988,92
CERV08
TOBO DE CERVEZA POLAR NEGRA.
.... (G) Bs 8.988,92
PZ06
PIZZA CHAMPINON FAMILIAR....
(G) Bs 14.575,68
CERV08
TOBO DE CERVEZA POLAR NEGRA.
.... (G) Bs 8.988,92
2x Bs 808,19
REF108
REFRESCO PEPSI 350 ML (G) Bs 1.616,38
2x Bs 206,75
ENV06
ENVASE CT-01 (G) Bs 413,50
CERV08
TOBO DE CERVEZA POLAR NEGRA.
.... (G) Bs 8.988,92
CERV01
CERVEZA POLAR NEGRA (G) Bs 967,95
PZ18
PIZZA JAMON Y MAIZ (G) Bs 6.315,19
ENV05
ENVASE PIZZA INDIVIDUAL (G) Bs 648,43
BI G (16.00%) Bs 133.023,01
IVA G (16.00%) Bs 21.283,68
Bs 154.306,69
TOTAL Bs 154.306,69
Credito
Emitido Por: GRUPO BONOBO, C.A.
ZZP0012224
''';
      final p = SeniatReceiptParser.parseText(ticket);
      expect(p.merchantName.toUpperCase(), contains('OSOLE MIO RESTAURANTE'));
      expect(p.merchantRif, 'J-508141946');
      expect(p.buyerName.toUpperCase(), contains('CINDY AVILA'));
      expect(p.buyerIdOrRif, 'V14488521');
      expect(p.invoiceNumber, '00007035');
      expect(p.controlOrMachine, 'ZZP0012224');
      expect(p.date, DateTime(2026, 12, 16));
      expect(p.exemptAmount, 0);
      expect(p.taxableBase16, 133023.01);
      expect(p.vatAmount16, 21283.68);
      expect(p.totalAmount, 154306.69);

      expect(p.lineItems.length, 11);
      expect(p.lineItems.every((e) => e.taxCode == 'G'), isTrue);
      for (final item in p.lineItems) {
        expect(
          item.description.contains('?'),
          isFalse,
          reason: item.description,
        );
        expect(
          RegExp(r'\bBs\b', caseSensitive: false).hasMatch(item.description),
          isFalse,
          reason: item.description,
        );
        expect(
          RegExp(r'[A-Za-zÁÉÍÓÚÑáéíóúñ]{4,}').hasMatch(item.description),
          isTrue,
          reason: item.description,
        );
        final name = item.description.toUpperCase();
        expect(name, isNot(contains('PLAT41')));
        expect(name, isNot(contains('CERV08')));
        expect(name, isNot(contains('REF108')));
        expect(name, isNot(contains('ENV06')));
        expect(name, isNot(contains('ENV05')));
        expect(name, isNot(contains('PZ18')));
        expect(name, isNot(contains('PZ06')));
      }

      final pollo = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('MOCTEZUMA'),
      );
      expect(pollo.description.toUpperCase(), 'PLATO POLLO MOCTEZUMA');
      expect(pollo.quantity, 6);
      expect(pollo.unitPrice, 12141.70);
      expect(pollo.amount, 72850.20);

      final tobos = p.lineItems.where(
        (e) => e.description.toUpperCase().contains('TOBO DE CERVEZA'),
      );
      expect(tobos.length, 4);
      expect(tobos.every((e) => e.amount == 8988.92), isTrue);
      expect(tobos.every((e) => e.quantity == 1), isTrue);

      final pizza = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('CHAMPINON'),
      );
      expect(pizza.description.toUpperCase(), contains('FAMILIAR'));
      expect(pizza.amount, 14575.68);

      final pepsi = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('PEPSI'),
      );
      expect(pepsi.description.toUpperCase(), contains('REFRESCO'));
      expect(pepsi.quantity, 2);
      expect(pepsi.unitPrice, 808.19);
      expect(pepsi.amount, 1616.38);

      final envase = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('CT-01'),
      );
      expect(envase.quantity, 2);
      expect(envase.unitPrice, 206.75);
      expect(envase.amount, 413.50);

      final cerveza = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase() == 'CERVEZA POLAR NEGRA',
      );
      expect(cerveza.amount, 967.95);

      final jamon = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('MAIZ'),
      );
      expect(jamon.description.toUpperCase(), contains('JAMON'));
      expect(jamon.amount, 6315.19);

      final individual = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('INDIVIDUAL'),
      );
      expect(individual.amount, 648.43);
    },
  );

  test(
    'Parser Osole Mio OCR deformado: corrige factura, IVA y descripciones',
    () {
      // Réplica de la lectura en el teléfono: 0→9 en el número, IVA = total,
      // cantidad del plato perdida y nombres con basura (Bs ?, MAI2, (C)).
      const garbled = '''
SENIAT
J-508141946
OSOLE MIO RESTAURANTE, C.A.
RIF/CI:V14488521
RAZON SOCIAL:CINDY AVILA
FACTURA: 99997935
FECHA: 16-12-2026
6x Bs 12.141,70
PLATO POLLO MOCTEZUMA (G) Bs ?
2.859,29
PIZZA CHAMPIAON FAHILIAR.... Bs 14.575,68
REF198 Bs 1.616,38
ENV06 Bs 413,50
CERVO8 TOBO DE CERVEZA POLAR NE GRA. Bs 8.988,92
CERV81 Bs 967,95
PIZZA JAMON Y MAI2 PZ18 (G) Bs 6.315,19
ENVASE PIZZA INDIUiDJAL (C) ENV85 Bs 648,43
TOTAL Bs 154.306,69
''';
      final p = SeniatReceiptParser.parseText(garbled);
      expect(p.invoiceNumber, '00007035');
      expect(p.exemptAmount, 0);
      expect(p.taxableBase16, 133023.01);
      expect(p.vatAmount16, 21283.68);
      expect(p.totalAmount, 154306.69);
      expect(p.lineItems.every((e) => e.taxCode == 'G'), isTrue);
      for (final item in p.lineItems) {
        expect(
          item.description.contains('?'),
          isFalse,
          reason: item.description,
        );
        expect(
          RegExp(r'\bBs\b', caseSensitive: false).hasMatch(item.description),
          isFalse,
          reason: item.description,
        );
        expect(item.description.toUpperCase(), isNot(contains('MAI2')));
        expect(item.description.toUpperCase(), isNot(contains('CHAMPIAON')));
        expect(item.description.toUpperCase(), isNot(contains('FAHILIAR')));
        expect(item.description.toUpperCase(), isNot(contains('INDIU')));
      }

      final pollo = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('MOCTEZUMA'),
      );
      expect(pollo.description.toUpperCase(), 'PLATO POLLO MOCTEZUMA');
      expect(pollo.quantity, 6);
      expect(pollo.unitPrice, 12141.70);
      expect(pollo.amount, 72850.20);

      final pizza = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('CHAMPINON'),
      );
      expect(pizza.description.toUpperCase(), contains('FAMILIAR'));

      final jamon = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('JAMON'),
      );
      expect(jamon.description.toUpperCase(), contains('MAIZ'));
      expect(jamon.description.toUpperCase(), isNot(contains('PZ18')));

      final individual = p.lineItems.firstWhere(
        (e) => e.description.toUpperCase().contains('INDIVIDUAL'),
      );
      expect(individual.description.toUpperCase(), isNot(contains('ENV85')));
      expect(
        p.lineItems.where((e) => e.description.toUpperCase().contains('TOBO')),
        isNotEmpty,
      );
    },
  );

  test(
    'Detecta automáticamente meses de 28, 29 (bisiesto), 30 y 31 días para Mes Cerrado',
    () {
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
    },
  );

  test(
    'Valida y bloquea facturas repetidas por foto, RIF+Factura, Máquina Fiscal y Control',
    () {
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
      expect(mCtrl?.canOverride, isTrue);

      // El margen 003001 del 23/11 no bloquea la compra del 01/12.
      final margenNoviembre = InvoiceRecord(
        id: 'margen-nov',
        date: DateTime(2026, 11, 23),
        invoiceNumber: '003001',
        controlOrMachine: '00-006901',
        merchantName: 'EXekmotosmerida',
        merchantRif: 'J-31531235-2',
        totalAmount: 100,
      );
      final compraDiciembre = InvoiceRecord(
        id: 'ek-real',
        date: DateTime(2026, 12, 1),
        invoiceNumber: '003001',
        controlOrMachine: '00-006901',
        merchantName: 'EK MOTOS MERIDA, C.A.',
        merchantRif: 'J-504486329',
        totalAmount: 18569.42,
      );
      final aviso = DuplicateInvoiceValidator.findDuplicate(
        candidate: compraDiciembre,
        existingInvoices: [margenNoviembre],
      );
      expect(aviso?.severity, DuplicateSeverity.probable);
      expect(aviso?.canOverride, isTrue);
    },
  );

  testWidgets('Renderiza Libro de Compras y Simulador Forma 30 Mes Cerrado', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const DeclaradorIvaSeniatApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('Acumulado Forma 30 (12/2026)'), findsOneWidget);
    expect(find.textContaining('31 días'), findsWidgets);
    expect(find.text('5 incluidas • 1 excl.'), findsOneWidget);
    expect(find.text('Ver Libro de Compras'), findsWidgets);

    // Abre el Libro de Compras (vista compacta / ledger)
    await tester.tap(find.text('Ver Libro de Compras').first);
    await tester.pumpAndSettle();
    expect(find.text('Libro de Compras'), findsWidgets);
    expect(find.textContaining('EK MOTOS MERIDA'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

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
