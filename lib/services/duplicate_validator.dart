import 'package:intl/intl.dart';

import '../models/tax_models.dart';

enum DuplicateSeverity {
  /// Coincidencia fiscal o de archivo inequívoca: no debe meterse repetida al Libro de Compras.
  exact,

  /// Coincidencia muy probable (misma fecha, comercio y montos exactos): requiere confirmación.
  probable,
}

class DuplicateInvoiceMatch {
  final DuplicateSeverity severity;
  final InvoiceRecord existing;
  final String reason;

  /// La misma foto no se puede volver a meter. Un número leído del margen
  /// del talonario sí: el usuario confirma si es otra compra.
  final bool canOverride;

  const DuplicateInvoiceMatch({
    required this.severity,
    required this.existing,
    required this.reason,
    this.canOverride = false,
  });
}

/// Validador de facturas repetidas para evitar duplicidad de créditos fiscales
/// en el Libro de Compras del SENIAT.
class DuplicateInvoiceValidator {
  static final DateFormat _dateFmt = DateFormat('dd/MM/yyyy');

  /// Busca si [candidate] ya existe en [existingInvoices].
  /// Si se está editando una factura ya guardada, pasa su [ignoreInvoiceId].
  static DuplicateInvoiceMatch? findDuplicate({
    required InvoiceRecord candidate,
    required List<InvoiceRecord> existingInvoices,
    String? ignoreInvoiceId,
  }) {
    final candInvNum = normalizeInvoiceNumber(candidate.invoiceNumber);
    final candRif = normalizeRif(candidate.merchantRif);
    final candMachineOrCtrl = normalizeCode(candidate.controlOrMachine);
    final candMerchant = normalizeMerchantName(candidate.merchantName);

    for (final existing in existingInvoices) {
      if (ignoreInvoiceId != null && existing.id == ignoreInvoiceId) {
        continue;
      }

      final exDateStr = _dateFmt.format(existing.date);

      // 1. Misma foto exacta (hash SHA-256 del archivo de galería/cámara)
      if (candidate.imageSha256 != null &&
          candidate.imageSha256!.isNotEmpty &&
          existing.imageSha256 == candidate.imageSha256) {
        return DuplicateInvoiceMatch(
          severity: DuplicateSeverity.exact,
          existing: existing,
          reason:
              'Esta misma foto de factura ya está cargada en el Libro (${existing.merchantName} • $exDateStr • ${SeniatFormat.bs(existing.totalAmount)} Bs.).',
        );
      }

      final exInvNum = normalizeInvoiceNumber(existing.invoiceNumber);
      final exRif = normalizeRif(existing.merchantRif);
      final exMachineOrCtrl = normalizeCode(existing.controlOrMachine);
      final exMerchant = normalizeMerchantName(existing.merchantName);
      final sameDay =
          candidate.date.year == existing.date.year &&
          candidate.date.month == existing.date.month &&
          candidate.date.day == existing.date.day;
      final identitySeverity = sameDay
          ? DuplicateSeverity.exact
          : DuplicateSeverity.probable;

      // 2. Misma Máquina Fiscal + mismo Nº de Factura (ej: ZZP0013247 + Factura 108981)
      if (candInvNum.isNotEmpty &&
          candInvNum == exInvNum &&
          candMachineOrCtrl.isNotEmpty &&
          candMachineOrCtrl == exMachineOrCtrl) {
        return DuplicateInvoiceMatch(
          severity: identitySeverity,
          existing: existing,
          canOverride: true,
          reason:
              'Factura repetida: Nº ${existing.invoiceNumber} con Máquina/Control ${existing.controlOrMachine} ya existe en el Libro ($exDateStr, período ${existing.periodKey}).',
        );
      }

      // 3. Mismo Nº de Control Serie B del mismo proveedor (cuando NO es serial de máquina Z...)
      final isFiscalMachineSerial = candMachineOrCtrl.startsWith('Z');
      if (!isFiscalMachineSerial &&
          candMachineOrCtrl.length >= 6 &&
          candMachineOrCtrl == exMachineOrCtrl &&
          (candRif.isEmpty || exRif.isEmpty || candRif == exRif)) {
        return DuplicateInvoiceMatch(
          severity: identitySeverity,
          existing: existing,
          canOverride: true,
          reason:
              'Nº de Control repetido (${existing.controlOrMachine}) en ${existing.merchantName} ($exDateStr).',
        );
      }

      // 4. Mismo RIF del proveedor + mismo Nº de Factura (ej: J505400738 + 00108981 == 108981)
      if (candInvNum.isNotEmpty &&
          candInvNum == exInvNum &&
          candRif.isNotEmpty &&
          candRif == exRif) {
        return DuplicateInvoiceMatch(
          severity: identitySeverity,
          existing: existing,
          canOverride: true,
          reason:
              'Factura repetida: la Factura Nº ${existing.invoiceNumber} del RIF ${existing.merchantRif} (${existing.merchantName}) ya está en el Libro ($exDateStr).',
        );
      }

      // 5. Mismo Nombre de Comercio + mismo Nº de Factura (cuando a alguna le falta el RIF)
      if (candInvNum.isNotEmpty &&
          candInvNum == exInvNum &&
          candMerchant.length >= 4 &&
          _merchantsMatch(candMerchant, exMerchant)) {
        return DuplicateInvoiceMatch(
          severity: identitySeverity,
          existing: existing,
          canOverride: true,
          reason:
              'Factura repetida: la Factura Nº ${existing.invoiceNumber} de ${existing.merchantName} ya está registrada ($exDateStr).',
        );
      }

      // 6. Posible duplicado: misma fecha + mismo comercio/RIF + mismo monto exacto (> 0)
      final sameTotal =
          candidate.totalAmount > 0 &&
          (candidate.totalAmount - existing.totalAmount).abs() < 0.005;
      final sameSupplier =
          (candRif.isNotEmpty && candRif == exRif) ||
          (candMerchant.length >= 4 &&
              _merchantsMatch(candMerchant, exMerchant));

      // Si ambas tienen Nº de factura distintos (ej: 2 compras iguales seguidas con tickets distintos),
      // solo alerta como probable si a alguna le falta el Nº de factura o si algún dígito pudo variar por OCR.
      final bothHaveDistinctInvoiceNumbers =
          candInvNum.isNotEmpty &&
          exInvNum.isNotEmpty &&
          candInvNum != exInvNum;

      if (sameDay &&
          sameTotal &&
          sameSupplier &&
          !bothHaveDistinctInvoiceNumbers) {
        return DuplicateInvoiceMatch(
          severity: DuplicateSeverity.probable,
          existing: existing,
          reason:
              'Posible factura repetida: ya tienes una compra en ${existing.merchantName} el $exDateStr por el mismo monto exacto (${SeniatFormat.bs(existing.totalAmount)} Bs.).',
        );
      }
    }

    return null;
  }

  /// Quita espacios, símbolos y ceros a la izquierda ("00001705" -> "1705").
  static String normalizeInvoiceNumber(String raw) {
    final alnum = raw.trim().toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
    if (alnum.isEmpty) return '';
    final stripped = alnum.replaceFirst(RegExp(r'^0+'), '');
    return stripped.isEmpty ? '0' : stripped;
  }

  static String normalizeRif(String raw) {
    return raw.trim().toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
  }

  static String normalizeCode(String raw) {
    return raw.trim().toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
  }

  static String normalizeMerchantName(String raw) {
    return raw
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'\b(C\.?A\.?|S\.?A\.?|S\.?R\.?L\.?)\b'), '')
        .replaceAll(RegExp(r'[^0-9A-ZÁÉÍÓÚÑ]'), '');
  }

  static bool _merchantsMatch(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    return a == b || a.contains(b) || b.contains(a);
  }
}
