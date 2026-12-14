import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/tax_models.dart';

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
      final invoices = ((decoded['invoices'] as List<dynamic>?) ?? const [])
          .map((e) => InvoiceRecord.fromJson(e as Map<String, dynamic>))
          .toList();
      final rawPeriods =
          (decoded['periods'] as Map<String, dynamic>?) ?? const {};
      final periods = <String, PeriodConfig>{};
      for (final entry in rawPeriods.entries) {
        periods[entry.key] =
            PeriodConfig.fromJson(entry.value as Map<String, dynamic>);
      }
      return AppRepositoryState(
        profile: profile,
        invoices: invoices,
        periods: periods,
      );
    } catch (_) {
      final seeded = buildInitialSeedData();
      await saveState(seeded);
      return seeded;
    }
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
        notes: 'Excluida automáticamente: factura a nombre de José Acosta (V10252227)',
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
