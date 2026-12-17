import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/tax_models.dart';
import 'seniat_ocr_service.dart';

class AppRepositoryState {
  final TaxpayerProfile profile;
  final List<InvoiceRecord> invoices;
  final Map<String, PeriodConfig> periods;

  const AppRepositoryState({
    required this.profile,
    required this.invoices,
    required this.periods,
  });
}

class StorageService {
  static const String _prefsKey = 'seniat_iva_app_state_v1';

  Future<AppRepositoryState> loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);

    if (raw == null || raw.isEmpty) {
      final seeded = buildInitialSeedData();
      await saveState(seeded);
      return seeded;
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final profile = TaxpayerProfile.fromJson(
        (decoded['profile'] as Map<String, dynamic>?) ?? const {},
      );
      final seedById = {
        for (final invoice in buildInitialSeedData().invoices)
          invoice.id: invoice,
      };
      final originalMaps =
          (decoded['invoices'] as List<dynamic>?) ?? const <dynamic>[];
      final invoices = <InvoiceRecord>[];
      for (final rawInvoice in originalMaps) {
        final record = InvoiceRecord.fromJson(
          rawInvoice as Map<String, dynamic>,
        );
        try {
          invoices.add(refreshStoredInvoice(record, seedById: seedById));
        } catch (_) {
          invoices.add(record);
        }
      }
      final rawPeriods =
          (decoded['periods'] as Map<String, dynamic>?) ?? const {};
      final periods = <String, PeriodConfig>{};
      for (final entry in rawPeriods.entries) {
        periods[entry.key] = PeriodConfig.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }
      final state = AppRepositoryState(
        profile: profile,
        invoices: invoices,
        periods: periods,
      );
      if (originalMaps.length == invoices.length) {
        var changed = false;
        for (var i = 0; i < invoices.length; i++) {
          final before = InvoiceRecord.fromJson(
            originalMaps[i] as Map<String, dynamic>,
          );
          if (_ledgerChanged(before, invoices[i])) {
            changed = true;
            break;
          }
        }
        if (changed) {
          await saveState(state);
        }
      }
      return state;
    } catch (_) {
      final seeded = buildInitialSeedData();
      await saveState(seeded);
      return seeded;
    }
  }

  /// Reescribe pie, número y artículos de una factura ya guardada.
  /// Los id `seed-*` con precios de relleno toman los renglones del ticket.
  static InvoiceRecord refreshStoredInvoice(
    InvoiceRecord invoice, {
    Map<String, InvoiceRecord>? seedById,
  }) {
    var inv = SeniatReceiptParser.repairStoredInvoice(invoice);
    final seed = seedById?[inv.id];
    if (seed != null && _seedLineItemsAreStale(inv)) {
      inv = inv.copyWith(lineItems: seed.lineItems);
    }
    return inv;
  }

  static bool _seedLineItemsAreStale(InvoiceRecord inv) {
    switch (inv.id) {
      case 'seed-2026-12-02-francistech':
        return inv.lineItems.any(
          (e) =>
              (e.amount - 4500).abs() < 0.01 ||
              (e.amount - 20931.59).abs() < 0.01,
        );
      case 'seed-2026-12-10-farmatodo':
        return inv.lineItems.any(
          (e) => e.description.contains('Artículo Farmatodo'),
        );
      case 'seed-2026-12-13-suraki-exento':
        return inv.lineItems.any(
          (e) => e.description == 'Compra exenta Suraki',
        );
      default:
        return false;
    }
  }

  static bool _ledgerChanged(InvoiceRecord before, InvoiceRecord after) {
    if (before.invoiceNumber != after.invoiceNumber) return true;
    if (before.merchantName != after.merchantName) return true;
    if ((before.exemptAmount - after.exemptAmount).abs() > 0.02) return true;
    if ((before.totalAmount - after.totalAmount).abs() > 0.02) return true;
    if ((before.taxableBase16 - after.taxableBase16).abs() > 0.02) return true;
    if ((before.vatAmount16 - after.vatAmount16).abs() > 0.02) return true;
    if (before.lineItems.length != after.lineItems.length) return true;
    for (var i = 0; i < before.lineItems.length; i++) {
      final a = before.lineItems[i];
      final b = after.lineItems[i];
      if (a.description != b.description || a.taxCode != b.taxCode) return true;
      if ((a.amount - b.amount).abs() > 0.02) return true;
    }
    return false;
  }

  Future<void> saveState(AppRepositoryState state) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode({
      'profile': state.profile.toJson(),
      'invoices': state.invoices.map((i) => i.toJson()).toList(),
      'periods': state.periods.map((k, v) => MapEntry(k, v.toJson())),
    });
    await prefs.setString(_prefsKey, payload);
  }

  /// Calcula la huella SHA-256 de una imagen para detectar si el mismo archivo/foto
  /// se intenta cargar dos veces desde la galería.
  Future<String?> computeImageSha256(String sourcePath) async {
    if (kIsWeb) return null;
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return sha256.convert(bytes).toString();
  }

  /// Guarda una copia persistente de la foto de la factura en el almacenamiento de la app.
  Future<String> persistReceiptImage(String sourcePath) async {
    if (kIsWeb) return sourcePath;
    final src = File(sourcePath);
    if (!await src.exists()) return sourcePath;

    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory('${dir.path}/facturas_seniat');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final ext = sourcePath.contains('.')
        ? sourcePath.substring(sourcePath.lastIndexOf('.'))
        : '.jpg';
    final fileName = 'factura_${DateTime.now().millisecondsSinceEpoch}$ext';
    final targetPath = '${targetDir.path}/$fileName';
    await src.copy(targetPath);
    return targetPath;
  }

  /// Datos iniciales precargados con tus facturas reales del período 12/2026
  /// y tu excedente de crédito fiscal anterior (983,49 Bs.).
  static AppRepositoryState buildInitialSeedData() {
    const profile = TaxpayerProfile(
      fullName: 'Doniel Alberto Acosta Contreras',
      rifOrCedula: 'V25237858',
    );

    final invoices = <InvoiceRecord>[
      InvoiceRecord(
        id: 'seed-2026-12-01-ekmotos',
        date: DateTime(2026, 12, 1, 12, 0),
        invoiceNumber: '003004',
        controlOrMachine: '00-006904',
        merchantName: 'EK MOTOS MERIDA, C.A.',
        merchantRif: 'J-504486329',
        buyerName: 'DONIEL ALBERTO ACOSTA CONTRERAS',
        buyerIdOrRif: 'V-25237858',
        exemptAmount: 0.00,
        taxableBase16: 16008.12,
        vatAmount16: 2561.30,
        totalAmount: 18569.42,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
        notes: 'Manilla derecha c/bomba delan. Owen II (Serie B)',
        lineItems: const [
          InvoiceLineItem(
            description: 'Manilla derecha c/bomba delan. Owen II',
            quantity: 1,
            unitPrice: 16008.12,
            amount: 16008.12,
            taxCode: 'G',
          ),
        ],
      ),
      InvoiceRecord(
        id: 'seed-2026-12-02-francistech',
        date: DateTime(2026, 12, 2, 16, 55),
        invoiceNumber: '00001705',
        controlOrMachine: 'ZZP0009170',
        merchantName: 'SERVICIOS TECNOLOGICOS FRANCISTECH',
        merchantRif: 'V-189668836',
        buyerName: 'Doniel Acosta',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 0.00,
        taxableBase16: 25431.59,
        vatAmount16: 4069.05,
        totalAmount: 29500.64,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
        notes: 'Mouse pad 80x40 + Carcasa para disco duro MHB201',
        lineItems: const [
          InvoiceLineItem(
            description: 'Mouse pad surtido 80x40',
            quantity: 1,
            unitPrice: 18384.67,
            amount: 18384.67,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Carcasa para disco duro MHB201',
            quantity: 1,
            unitPrice: 7046.92,
            amount: 7046.92,
            taxCode: 'G',
          ),
        ],
      ),
      InvoiceRecord(
        id: 'seed-2026-12-05-suraki-doniel',
        date: DateTime(2026, 12, 5, 21, 4),
        invoiceNumber: '00108981',
        controlOrMachine: 'ZZP0013247',
        merchantName: 'HIPER SURAKI, C.A.',
        merchantRif: 'J-505400738',
        buyerName: 'DONIEL ACOSTA',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 0.00,
        taxableBase16: 4777.78,
        vatAmount16: 764.44,
        totalAmount: 5542.22,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
        notes: 'Jamón Estándar Villa Julia',
        lineItems: const [
          InvoiceLineItem(
            description: 'Jamón Estándar Villa Julia',
            quantity: 1,
            unitPrice: 4777.78,
            amount: 4777.78,
            taxCode: 'G',
          ),
        ],
      ),
      InvoiceRecord(
        id: 'seed-2026-12-05-suraki-jose',
        date: DateTime(2026, 12, 5, 21, 6),
        invoiceNumber: '00108982',
        controlOrMachine: 'ZZP0013247',
        merchantName: 'HIPER SURAKI, C.A.',
        merchantRif: 'J-505400738',
        buyerName: 'JOSE ACOSTA',
        buyerIdOrRif: 'V10252227',
        exemptAmount: 6474.02,
        taxableBase16: 983.17,
        vatAmount16: 157.31,
        totalAmount: 7614.50,
        includeInDeclaration: false,
        hasFiscalCreditRight: false,
        notes:
            'Excluida automáticamente: factura a nombre de José Acosta (V10252227)',
        lineItems: const [
          InvoiceLineItem(
            description: 'Productos surtidos (exentos)',
            quantity: 1,
            amount: 6474.02,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'Productos gravados 16%',
            quantity: 1,
            amount: 983.17,
            taxCode: 'G',
          ),
        ],
      ),
      InvoiceRecord(
        id: 'seed-2026-12-10-farmatodo',
        date: DateTime(2026, 12, 10, 20, 18),
        invoiceNumber: '00160247',
        controlOrMachine: 'Z1F0022378',
        merchantName: 'FARMATODO, C.A.',
        merchantRif: 'J-000202001',
        buyerName: 'Doniel Alberto Acosta Contreras',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 0.00,
        taxableBase16: 8617.29,
        vatAmount16: 1378.77,
        totalAmount: 9996.06,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
        notes: 'Compra gravada 16% (8 artículos)',
        lineItems: const [
          InvoiceLineItem(
            description: 'Cocosette Maxi 50 g',
            quantity: 1,
            unitPrice: 790.52,
            amount: 790.52,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Susy Maxi 50 g',
            quantity: 1,
            unitPrice: 790.52,
            amount: 790.52,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Bolsa de cliente',
            quantity: 1,
            unitPrice: 30.22,
            amount: 30.22,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Toallas húmedas Mimlot Aloe',
            quantity: 1,
            unitPrice: 3539.66,
            amount: 3539.66,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Galleta Oreo americano 48 g',
            quantity: 1,
            unitPrice: 613.79,
            amount: 613.79,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Galleta Oreo chocolate 48 g',
            quantity: 1,
            unitPrice: 669.83,
            amount: 669.83,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Bolsa de regalo de Navidad',
            quantity: 1,
            unitPrice: 755.17,
            amount: 755.17,
            taxCode: 'G',
          ),
          InvoiceLineItem(
            description: 'Chocolate Bolero cru 2x',
            quantity: 1,
            unitPrice: 1427.59,
            amount: 1427.59,
            taxCode: 'G',
          ),
        ],
      ),
      InvoiceRecord(
        id: 'seed-2026-12-13-suraki-exento',
        date: DateTime(2026, 12, 13, 18, 21),
        invoiceNumber: '00035898',
        controlOrMachine: 'ZZP0025377',
        merchantName: 'HIPER SURAKI, C.A.',
        merchantRif: 'J-505400738',
        buyerName: 'DONIEL ACOSTA',
        buyerIdOrRif: 'V25237858',
        exemptAmount: 7883.39,
        taxableBase16: 0.00,
        vatAmount16: 0.00,
        totalAmount: 7883.39,
        includeInDeclaration: true,
        hasFiscalCreditRight: true,
        notes: 'Compra 100% Exenta (E) -> Casilla 30',
        lineItems: const [
          InvoiceLineItem(
            description: 'Arroz tradicional Mar',
            quantity: 1,
            unitPrice: 798.63,
            amount: 798.63,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'Harina de maíz blanco',
            quantity: 1,
            unitPrice: 817.42,
            amount: 817.42,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'Muslo de pollo',
            quantity: 1,
            unitPrice: 2542.45,
            amount: 2542.45,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'Pan pinita Surpan',
            quantity: 1,
            unitPrice: 216.18,
            amount: 216.18,
            taxCode: 'E',
          ),
          InvoiceLineItem(
            description: 'Salchichas a granel',
            quantity: 1,
            unitPrice: 3508.79,
            amount: 3508.79,
            taxCode: 'E',
          ),
        ],
      ),
    ];

    final periods = <String, PeriodConfig>{
      '12/2026': const PeriodConfig(
        periodKey: '12/2026',
        previousMonthCredit: 983.49,
      ),
    };

    return AppRepositoryState(
      profile: profile,
      invoices: invoices,
      periods: periods,
    );
  }
}
