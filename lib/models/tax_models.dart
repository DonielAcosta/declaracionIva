import 'package:intl/intl.dart';

/// Utilidades de formato numérico exigidas por el portal del SENIAT.
class SeniatFormat {
  static final NumberFormat _veFormat = NumberFormat('#,##0.00', 'es_VE');

  /// Formato visual venezolano con separador de miles y coma decimal (ej: 54.834,78).
  static String bs(double value) {
    final fixed = round2(value);
    return _veFormat.format(fixed);
  }

  /// Formato exacto para pegar en las casillas del portal SENIAT:
  /// SIN puntos de miles y CON coma decimal (ej: 54834,78).
  static String portalInput(double value) {
    final fixed = round2(value);
    return fixed.toStringAsFixed(2).replaceAll('.', ',');
  }

  /// Parsea un texto escrito por el usuario o extraído por OCR (ej: "25.431,59" o "25431.59").
  static double parseAmount(String raw) {
    // Conserva dígitos, coma, punto y espacios (OCR usa espacio como miles)
    var cleaned = raw.replaceAll(RegExp(r'[^0-9,.\-\s]'), '').trim();
    if (cleaned.isEmpty) return 0.0;

    // "25 431,59" → "25.431,59"
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'(\d)\s+(\d{3})\b'),
      (m) => '${m[1]}.${m[2]}',
    );
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), '');

    final lastComma = cleaned.lastIndexOf(',');
    final lastDot = cleaned.lastIndexOf('.');

    if (lastComma > lastDot) {
      // Formato venezolano: 25.431,59 -> quitar puntos y cambiar coma por punto
      cleaned = cleaned.replaceAll('.', '').replaceAll(',', '.');
    } else if (lastDot > lastComma && lastComma != -1) {
      // Formato anglosajón con comas de miles: 25,431.59
      cleaned = cleaned.replaceAll(',', '');
    } else if (lastComma != -1 && lastDot == -1) {
      cleaned = cleaned.replaceAll(',', '.');
    } else if (lastDot != -1 && lastComma == -1) {
      // "25.431.59" (OCR confundió coma) → último punto es decimal
      final parts = cleaned.split('.');
      if (parts.length > 2) {
        final dec = parts.removeLast();
        cleaned = '${parts.join('')}.$dec';
      }
    }

    return round2(double.tryParse(cleaned) ?? 0.0);
  }

  static double round2(double value) {
    return (value * 100).roundToDouble() / 100.0;
  }

  /// BI e IVA cierran la alícuota general (IVA ≈ base × 16%).
  static bool biIvaPairCloses(double bi, double iva) {
    if (bi < 1 || iva < 0) return false;
    final expect = round2(bi * 0.16);
    final tol = bi * 0.004;
    final limit = tol < 0.08 ? 0.08 : tol;
    return (expect - iva).abs() <= limit;
  }

  /// Un solo dígito distinto, típico de un 0 leído como 8 o 9.
  static bool oneOcrDigitApart(double a, double b) {
    final sa = a.toStringAsFixed(2);
    final sb = b.toStringAsFixed(2);
    if (sa.length != sb.length) return false;
    var diffs = 0;
    for (var i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) diffs++;
    }
    return diffs == 1;
  }

  /// Exento que hace cerrar TOTAL = EXENTO + BI + IVA, cuando el guardado
  /// es imposible (mayor que el total) o difiere en un solo dígito de OCR.
  static double? impliedExemptIfInconsistent({
    required double exempt,
    required double taxableBase16,
    required double vatAmount16,
    required double total,
  }) {
    final bi = round2(taxableBase16);
    final iva = round2(vatAmount16);
    final tot = round2(total);
    final ex = round2(exempt);
    if (tot <= 0 || bi <= 0.01 || iva <= 0.01) return null;
    if (!biIvaPairCloses(bi, iva)) return null;
    if (tot + 0.05 < bi + iva) return null;
    final implied = round2(tot - bi - iva);
    if (implied < -0.001) return null;
    if ((ex - implied).abs() <= 0.05) return null;
    final impossible = ex > tot + 0.05;
    if (impossible || oneOcrDigitApart(ex, implied)) {
      return implied < 0 ? 0 : implied;
    }
    return null;
  }

  /// Máquinas fiscales rellenan el número con ceros. El térmico lee 0 como 9
  /// y a veces como 8. 99997935 → 00007035 y 99836428 → 00036428.
  /// El reemplazo de todos los 9 va primero: si no, 99997935 quedaría 00007935.
  static String repairThermalInvoiceNumber(String n) {
    final raw = n.trim();
    if (RegExp(r'^9\d{7}$').hasMatch(raw) &&
        RegExp('9').allMatches(raw).length >= 5) {
      final repaired = raw.replaceAll('9', '0');
      if (repaired.startsWith('000') && !RegExp(r'^0+$').hasMatch(repaired)) {
        return repaired;
      }
    }
    final lead = RegExp(r'^[89]{3,}').firstMatch(raw);
    if (lead != null && raw.length == 8 && raw.startsWith('9')) {
      final prefix = lead.group(0)!;
      final repaired = ('0' * prefix.length) + raw.substring(prefix.length);
      if (repaired.startsWith('000') && !RegExp(r'^0+$').hasMatch(repaired)) {
        return repaired;
      }
    }
    return raw;
  }

  static String periodKeyFromDate(DateTime date) {
    final mm = date.month.toString().padLeft(2, '0');
    return '$mm/${date.year}';
  }

  /// Devuelve la cantidad exacta de días del mes (28, 29 en bisiesto, 30 o 31)
  /// para un período en formato "MM/YYYY".
  static int daysInPeriod(String periodKey) {
    final (month, year) = _parsePeriod(periodKey);
    // El día 0 del mes siguiente en Dart devuelve el último día exacto del mes actual (28, 29, 30 o 31)
    return DateTime(year, month + 1, 0).day;
  }

  /// Devuelve el instante exacto de cierre del mes (último día 28/29/30/31 a las 23:59:59).
  static DateTime closingDateOfPeriod(String periodKey) {
    final (month, year) = _parsePeriod(periodKey);
    final lastDay = daysInPeriod(periodKey);
    return DateTime(year, month, lastDay, 23, 59, 59);
  }

  /// Indica si el año del período es bisiesto (relevante cuando Febrero trae 29 días).
  static bool isLeapYearPeriod(String periodKey) {
    final (_, year) = _parsePeriod(periodKey);
    return (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
  }

  /// Detecta automáticamente si el mes ya cerró según la fecha actual
  /// respetando si el mes trae 28, 29, 30 o 31 días.
  static bool isPeriodClosedByCalendar(String periodKey, {DateTime? now}) {
    final current = now ?? DateTime.now();
    return current.isAfter(closingDateOfPeriod(periodKey));
  }

  /// Días restantes hasta el cierre del mes (0 si hoy es el último día o si ya cerró).
  static int daysRemainingToClose(String periodKey, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final todayDateOnly = DateTime(current.year, current.month, current.day);
    final (month, year) = _parsePeriod(periodKey);
    final lastDayDateOnly = DateTime(year, month, daysInPeriod(periodKey));
    final diff = lastDayDateOnly.difference(todayDateOnly).inDays;
    return diff > 0 ? diff : 0;
  }

  /// Texto descriptivo del rango y cantidad de días del mes (ej: "01/12/2026 al 31/12/2026 (31 días)").
  static String periodRangeDescription(String periodKey) {
    final (month, year) = _parsePeriod(periodKey);
    final mm = month.toString().padLeft(2, '0');
    final lastDay = daysInPeriod(periodKey);
    final leapNote = (month == 2 && lastDay == 29) ? ', bisiesto' : '';
    return '01/$mm/$year al $lastDay/$mm/$year ($lastDay días$leapNote)';
  }

  static (int, int) _parsePeriod(String periodKey) {
    final parts = periodKey.split('/');
    if (parts.length != 2) {
      final now = DateTime.now();
      return (now.month, now.year);
    }
    final m = (int.tryParse(parts[0]) ?? 1).clamp(1, 12);
    final y = int.tryParse(parts[1]) ?? DateTime.now().year;
    return (m, y);
  }

  static String periodLabel(String periodKey) {
    const months = [
      'Enero',
      'Febrero',
      'Marzo',
      'Abril',
      'Mayo',
      'Junio',
      'Julio',
      'Agosto',
      'Septiembre',
      'Octubre',
      'Noviembre',
      'Diciembre',
    ];
    final parts = periodKey.split('/');
    if (parts.length != 2) return periodKey;
    final m = int.tryParse(parts[0]) ?? 1;
    final monthName = (m >= 1 && m <= 12) ? months[m - 1] : parts[0];
    return '$monthName ${parts[1]} ($periodKey)';
  }
}

class TaxpayerProfile {
  final String fullName;
  final String rifOrCedula;
  final String geminiApiKey;

  const TaxpayerProfile({
    required this.fullName,
    required this.rifOrCedula,
    this.geminiApiKey = '',
  });

  /// Extrae los primeros 8 dígitos base de la cédula/RIF para comparar titularidad.
  String get normalizedBaseDigits {
    final digits = rifOrCedula.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 9 &&
        (rifOrCedula.toUpperCase().startsWith('V') ||
            rifOrCedula.toUpperCase().startsWith('E'))) {
      return digits.substring(0, digits.length - 1);
    }
    return digits;
  }

  TaxpayerProfile copyWith({
    String? fullName,
    String? rifOrCedula,
    String? geminiApiKey,
  }) {
    return TaxpayerProfile(
      fullName: fullName ?? this.fullName,
      rifOrCedula: rifOrCedula ?? this.rifOrCedula,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
    );
  }

  Map<String, dynamic> toJson() => {
    'fullName': fullName,
    'rifOrCedula': rifOrCedula,
    'geminiApiKey': geminiApiKey,
  };

  factory TaxpayerProfile.fromJson(Map<String, dynamic> json) {
    return TaxpayerProfile(
      fullName:
          (json['fullName'] as String?) ?? 'Doniel Alberto Acosta Contreras',
      rifOrCedula: (json['rifOrCedula'] as String?) ?? 'V25237858',
      geminiApiKey: (json['geminiApiKey'] as String?) ?? '',
    );
  }
}

/// Artículo / renglón leído de la factura fiscal (descripción y precio).
class InvoiceLineItem {
  final String description;
  final double quantity;
  final double unitPrice;
  final double amount;

  /// Código de alícuota del ticket: E (exento), G (general 16%), A, R, etc.
  final String taxCode;

  const InvoiceLineItem({
    required this.description,
    this.quantity = 1.0,
    this.unitPrice = 0.0,
    required this.amount,
    this.taxCode = '',
  });

  String get taxLabel {
    switch (taxCode.toUpperCase()) {
      case 'E':
        return 'Exento (E)';
      case 'G':
        return 'Gravado 16% (G)';
      case 'A':
        return 'Adicional (A)';
      case 'R':
        return 'Reducida (R)';
      default:
        return taxCode.isEmpty ? 'Sin marca' : taxCode;
    }
  }

  InvoiceLineItem copyWith({
    String? description,
    double? quantity,
    double? unitPrice,
    double? amount,
    String? taxCode,
  }) {
    return InvoiceLineItem(
      description: description ?? this.description,
      quantity: quantity ?? this.quantity,
      unitPrice: unitPrice ?? this.unitPrice,
      amount: amount ?? this.amount,
      taxCode: taxCode ?? this.taxCode,
    );
  }

  Map<String, dynamic> toJson() => {
    'description': description,
    'quantity': quantity,
    'unitPrice': unitPrice,
    'amount': amount,
    'taxCode': taxCode,
  };

  factory InvoiceLineItem.fromJson(Map<String, dynamic> json) {
    return InvoiceLineItem(
      description: (json['description'] as String?) ?? '',
      quantity: (json['quantity'] as num?)?.toDouble() ?? 1.0,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0.0,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      taxCode: (json['taxCode'] as String?) ?? '',
    );
  }
}

class InvoiceRecord {
  final String id;
  final DateTime date;
  final String invoiceNumber;
  final String controlOrMachine;
  final String merchantName;
  final String merchantRif;
  final String buyerName;
  final String buyerIdOrRif;
  final double exemptAmount;
  final double taxableBase16;
  final double vatAmount16;
  final double taxableBase8;
  final double vatAmount8;
  final double taxableBase31;
  final double vatAmount31;
  final double totalAmount;
  final bool includeInDeclaration;
  final bool hasFiscalCreditRight;
  final String? imagePath;
  final String? imageSha256;
  final String? rawOcrText;
  final String notes;
  final List<InvoiceLineItem> lineItems;

  const InvoiceRecord({
    required this.id,
    required this.date,
    required this.invoiceNumber,
    this.controlOrMachine = '',
    required this.merchantName,
    this.merchantRif = '',
    this.buyerName = '',
    this.buyerIdOrRif = '',
    this.exemptAmount = 0.0,
    this.taxableBase16 = 0.0,
    this.vatAmount16 = 0.0,
    this.taxableBase8 = 0.0,
    this.vatAmount8 = 0.0,
    this.taxableBase31 = 0.0,
    this.vatAmount31 = 0.0,
    required this.totalAmount,
    this.includeInDeclaration = true,
    this.hasFiscalCreditRight = true,
    this.imagePath,
    this.imageSha256,
    this.rawOcrText,
    this.notes = '',
    this.lineItems = const [],
  });

  String get periodKey => SeniatFormat.periodKeyFromDate(date);

  double get totalVat =>
      SeniatFormat.round2(vatAmount16 + vatAmount8 + vatAmount31);

  double get totalTaxableBase =>
      SeniatFormat.round2(taxableBase16 + taxableBase8 + taxableBase31);

  /// Verifica si el RIF/Cédula impreso en la factura coincide con el contribuyente configurado.
  bool matchesTaxpayer(TaxpayerProfile profile) {
    final buyerDigits = buyerIdOrRif.replaceAll(RegExp(r'[^0-9]'), '');
    final ownerBase = profile.normalizedBaseDigits;
    if (buyerDigits.isEmpty || ownerBase.isEmpty) return true;
    return buyerDigits.startsWith(ownerBase) ||
        ownerBase.startsWith(buyerDigits);
  }

  /// Advierte si en la factura solo imprimieron la cédula (7-8 dígitos) sin el dígito verificador del RIF.
  bool get isMissingRifCheckDigit {
    final upper = buyerIdOrRif.trim().toUpperCase();
    final digits = upper.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return false;
    if (upper.startsWith('J') || upper.startsWith('G')) {
      return digits.length < 9;
    }
    return digits.length <= 8;
  }

  /// Corrige el pie fiscal y el número de factura ya guardados.
  ///
  /// Exento 100% truncado: casilla 30 usa el total (3.852,28 → 7.883,39).
  /// Mixto con BI/IVA al 16% que no cierra: el exento pasa a ser
  /// total − base − IVA (8.824,23 → 8.024,23 con total 8.329,46).
  InvoiceRecord repairedFiscalAmounts() {
    final number = SeniatFormat.repairThermalInvoiceNumber(invoiceNumber);
    InvoiceRecord withNumber(InvoiceRecord record) {
      if (record.invoiceNumber == number) return record;
      return record.copyWith(invoiceNumber: number);
    }

    final bi = SeniatFormat.round2(taxableBase16);
    final iva = SeniatFormat.round2(vatAmount16);
    final otherBi = SeniatFormat.round2(taxableBase8 + taxableBase31);
    final total = SeniatFormat.round2(totalAmount);
    final exempt = SeniatFormat.round2(exemptAmount);

    if (total <= 0) return withNumber(this);
    if (bi <= 0.01 && iva <= 0.01 && otherBi <= 0.01) {
      if (exempt < 0.01 || exempt < total * 0.85) {
        if ((exempt - total).abs() < 0.05) return withNumber(this);
        return withNumber(copyWith(exemptAmount: total, totalAmount: total));
      }
      return withNumber(this);
    }

    if (otherBi <= 0.01) {
      final implied = SeniatFormat.impliedExemptIfInconsistent(
        exempt: exempt,
        taxableBase16: bi,
        vatAmount16: iva,
        total: total,
      );
      if (implied != null) {
        return withNumber(copyWith(exemptAmount: implied, totalAmount: total));
      }
    }
    return withNumber(this);
  }

  InvoiceRecord copyWith({
    String? id,
    DateTime? date,
    String? invoiceNumber,
    String? controlOrMachine,
    String? merchantName,
    String? merchantRif,
    String? buyerName,
    String? buyerIdOrRif,
    double? exemptAmount,
    double? taxableBase16,
    double? vatAmount16,
    double? taxableBase8,
    double? vatAmount8,
    double? taxableBase31,
    double? vatAmount31,
    double? totalAmount,
    bool? includeInDeclaration,
    bool? hasFiscalCreditRight,
    String? imagePath,
    String? imageSha256,
    String? rawOcrText,
    String? notes,
    List<InvoiceLineItem>? lineItems,
  }) {
    return InvoiceRecord(
      id: id ?? this.id,
      date: date ?? this.date,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      controlOrMachine: controlOrMachine ?? this.controlOrMachine,
      merchantName: merchantName ?? this.merchantName,
      merchantRif: merchantRif ?? this.merchantRif,
      buyerName: buyerName ?? this.buyerName,
      buyerIdOrRif: buyerIdOrRif ?? this.buyerIdOrRif,
      exemptAmount: exemptAmount ?? this.exemptAmount,
      taxableBase16: taxableBase16 ?? this.taxableBase16,
      vatAmount16: vatAmount16 ?? this.vatAmount16,
      taxableBase8: taxableBase8 ?? this.taxableBase8,
      vatAmount8: vatAmount8 ?? this.vatAmount8,
      taxableBase31: taxableBase31 ?? this.taxableBase31,
      vatAmount31: vatAmount31 ?? this.vatAmount31,
      totalAmount: totalAmount ?? this.totalAmount,
      includeInDeclaration: includeInDeclaration ?? this.includeInDeclaration,
      hasFiscalCreditRight: hasFiscalCreditRight ?? this.hasFiscalCreditRight,
      imagePath: imagePath ?? this.imagePath,
      imageSha256: imageSha256 ?? this.imageSha256,
      rawOcrText: rawOcrText ?? this.rawOcrText,
      notes: notes ?? this.notes,
      lineItems: lineItems ?? this.lineItems,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'date': date.toIso8601String(),
    'invoiceNumber': invoiceNumber,
    'controlOrMachine': controlOrMachine,
    'merchantName': merchantName,
    'merchantRif': merchantRif,
    'buyerName': buyerName,
    'buyerIdOrRif': buyerIdOrRif,
    'exemptAmount': exemptAmount,
    'taxableBase16': taxableBase16,
    'vatAmount16': vatAmount16,
    'taxableBase8': taxableBase8,
    'vatAmount8': vatAmount8,
    'taxableBase31': taxableBase31,
    'vatAmount31': vatAmount31,
    'totalAmount': totalAmount,
    'includeInDeclaration': includeInDeclaration,
    'hasFiscalCreditRight': hasFiscalCreditRight,
    'imagePath': imagePath,
    'imageSha256': imageSha256,
    'rawOcrText': rawOcrText,
    'notes': notes,
    'lineItems': lineItems.map((e) => e.toJson()).toList(),
  };

  factory InvoiceRecord.fromJson(Map<String, dynamic> json) {
    final rawItems = json['lineItems'];
    final items = <InvoiceLineItem>[];
    if (rawItems is List) {
      for (final e in rawItems) {
        if (e is Map<String, dynamic>) {
          items.add(InvoiceLineItem.fromJson(e));
        }
      }
    }
    return InvoiceRecord(
      id: json['id'] as String,
      date: DateTime.parse(json['date'] as String),
      invoiceNumber: (json['invoiceNumber'] as String?) ?? '',
      controlOrMachine: (json['controlOrMachine'] as String?) ?? '',
      merchantName: (json['merchantName'] as String?) ?? '',
      merchantRif: (json['merchantRif'] as String?) ?? '',
      buyerName: (json['buyerName'] as String?) ?? '',
      buyerIdOrRif: (json['buyerIdOrRif'] as String?) ?? '',
      exemptAmount: (json['exemptAmount'] as num?)?.toDouble() ?? 0.0,
      taxableBase16: (json['taxableBase16'] as num?)?.toDouble() ?? 0.0,
      vatAmount16: (json['vatAmount16'] as num?)?.toDouble() ?? 0.0,
      taxableBase8: (json['taxableBase8'] as num?)?.toDouble() ?? 0.0,
      vatAmount8: (json['vatAmount8'] as num?)?.toDouble() ?? 0.0,
      taxableBase31: (json['taxableBase31'] as num?)?.toDouble() ?? 0.0,
      vatAmount31: (json['vatAmount31'] as num?)?.toDouble() ?? 0.0,
      totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0.0,
      includeInDeclaration: (json['includeInDeclaration'] as bool?) ?? true,
      hasFiscalCreditRight: (json['hasFiscalCreditRight'] as bool?) ?? true,
      imagePath: json['imagePath'] as String?,
      imageSha256: json['imageSha256'] as String?,
      rawOcrText: json['rawOcrText'] as String?,
      notes: (json['notes'] as String?) ?? '',
      lineItems: items,
    );
  }
}

class PeriodConfig {
  final String periodKey;

  /// `null` = modo automático (cierra solo al terminar el día 28, 29, 30 o 31 del mes).
  /// `true` = cerrado manualmente antes de fin de mes.
  /// `false` = reabierto manualmente para agregar facturas rezagadas de un mes ya vencido.
  final bool? manualCloseOverride;
  final DateTime? closedAt;
  final double previousMonthCredit; // Casilla 20
  final double
  salesExempt; // Casilla 40 (opcional para prorrata/autoliquidación)
  final double salesTaxable16; // Casilla 42 (opcional para autoliquidación)
  final double withholdings; // Retenciones del período/acumuladas

  const PeriodConfig({
    required this.periodKey,
    this.manualCloseOverride,
    this.closedAt,
    this.previousMonthCredit = 0.0,
    this.salesExempt = 0.0,
    this.salesTaxable16 = 0.0,
    this.withholdings = 0.0,
  });

  int get daysInMonth => SeniatFormat.daysInPeriod(periodKey);

  DateTime get closingDate => SeniatFormat.closingDateOfPeriod(periodKey);

  bool isClosedByCalendar({DateTime? now}) =>
      SeniatFormat.isPeriodClosedByCalendar(periodKey, now: now);

  /// Estado real de cierre combinando detección automática (28/29/30/31) y ajuste manual si existe.
  bool isEffectivelyClosed({DateTime? now}) {
    if (manualCloseOverride != null) return manualCloseOverride!;
    return isClosedByCalendar(now: now);
  }

  /// Mantiene compatibilidad directa con la hora actual del sistema.
  bool get isClosed => isEffectivelyClosed();

  String statusBannerText({DateTime? now}) {
    final current = now ?? DateTime.now();
    final totalDays = daysInMonth;
    final closeDt = closingDate;
    final dd = closeDt.day.toString().padLeft(2, '0');
    final mm = closeDt.month.toString().padLeft(2, '0');
    final closeStr = '$dd/$mm/${closeDt.year}';
    final calendarClosed = isClosedByCalendar(now: current);
    final effectiveClosed = isEffectivelyClosed(now: current);

    if (effectiveClosed && calendarClosed) {
      return 'MES CERRADO AUTOMÁTICAMENTE • Cerró el $closeStr ($totalDays días)';
    }
    if (effectiveClosed && !calendarClosed) {
      return 'MES CERRADO ANTICIPADO • Fin real del mes: $closeStr ($totalDays días)';
    }
    if (!effectiveClosed && calendarClosed) {
      return 'REABIERTO TEMPORALMENTE • Mes vencido el $closeStr ($totalDays días)';
    }

    final remaining = SeniatFormat.daysRemainingToClose(
      periodKey,
      now: current,
    );
    if (remaining == 0) {
      return 'ÚLTIMO DÍA DEL MES ($closeStr • $totalDays días) • Cierra hoy a las 23:59';
    }
    return 'MES EN CURSO ($totalDays días) • Cierra el $closeStr (faltan $remaining días)';
  }

  PeriodConfig copyWith({
    String? periodKey,
    Object? manualCloseOverride = _unset,
    DateTime? closedAt,
    double? previousMonthCredit,
    double? salesExempt,
    double? salesTaxable16,
    double? withholdings,
  }) {
    return PeriodConfig(
      periodKey: periodKey ?? this.periodKey,
      manualCloseOverride: identical(manualCloseOverride, _unset)
          ? this.manualCloseOverride
          : manualCloseOverride as bool?,
      closedAt: closedAt ?? this.closedAt,
      previousMonthCredit: previousMonthCredit ?? this.previousMonthCredit,
      salesExempt: salesExempt ?? this.salesExempt,
      salesTaxable16: salesTaxable16 ?? this.salesTaxable16,
      withholdings: withholdings ?? this.withholdings,
    );
  }

  static const Object _unset = Object();

  Map<String, dynamic> toJson() => {
    'periodKey': periodKey,
    'manualCloseOverride': manualCloseOverride,
    'closedAt': closedAt?.toIso8601String(),
    'previousMonthCredit': previousMonthCredit,
    'salesExempt': salesExempt,
    'salesTaxable16': salesTaxable16,
    'withholdings': withholdings,
  };

  factory PeriodConfig.fromJson(Map<String, dynamic> json) {
    bool? override;
    if (json.containsKey('manualCloseOverride')) {
      override = json['manualCloseOverride'] as bool?;
    } else if (json['isClosed'] == true) {
      override = true;
    }
    return PeriodConfig(
      periodKey: json['periodKey'] as String,
      manualCloseOverride: override,
      closedAt: json['closedAt'] != null
          ? DateTime.tryParse(json['closedAt'] as String)
          : null,
      previousMonthCredit:
          (json['previousMonthCredit'] as num?)?.toDouble() ?? 0.0,
      salesExempt: (json['salesExempt'] as num?)?.toDouble() ?? 0.0,
      salesTaxable16: (json['salesTaxable16'] as num?)?.toDouble() ?? 0.0,
      withholdings: (json['withholdings'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Resultado calculado idéntico a la pantalla de Créditos Fiscales (Forma 30) del portal SENIAT.
class Forma30Summary {
  final String periodKey;
  final int includedInvoicesCount;
  final int excludedInvoicesCount;

  // Filas 10 a 26 (Créditos Fiscales)
  final double
  casilla30; // Compras no gravadas y/o sin derecho a crédito fiscal
  final double
  casilla33; // Base imponible compras internas alícuota general (16%)
  final double
  casilla34; // Crédito fiscal 16% calculado por portal (casilla33 * 0.16)
  final double casilla332; // Base imponible alícuota general + adicional (31%)
  final double casilla342; // Crédito fiscal 31%
  final double casilla333; // Base imponible alícuota reducida (8%)
  final double casilla343; // Crédito fiscal 8%
  final double casilla35; // Total compras del período
  final double casilla36; // Total créditos fiscales del período
  final double casilla70; // Créditos fiscales totalmente deducibles
  final double casilla37; // Créditos fiscales por aplicación de prorrata
  final double casilla71; // Total créditos fiscales deducibles (70 + 37)
  final double casilla20; // Excedente créditos fiscales del mes anterior
  final double casilla39; // TOTAL CRÉDITOS FISCALES (71 + 20)

  // Verificación contra suma de tickets físicos y autoliquidación opcional
  final double sumPrintedVatOnReceipts;
  final double totalFacturadoIncluido;
  final bool appliesProrrata;
  final double prorrataPercentage;
  final double debitoFiscal43;
  final double cuotaTributaria;
  final double impuestoAPagar90;
  final double excedenteProximoMes60;

  const Forma30Summary({
    required this.periodKey,
    required this.includedInvoicesCount,
    required this.excludedInvoicesCount,
    required this.casilla30,
    required this.casilla33,
    required this.casilla34,
    required this.casilla332,
    required this.casilla342,
    required this.casilla333,
    required this.casilla343,
    required this.casilla35,
    required this.casilla36,
    required this.casilla70,
    required this.casilla37,
    required this.casilla71,
    required this.casilla20,
    required this.casilla39,
    required this.sumPrintedVatOnReceipts,
    required this.totalFacturadoIncluido,
    required this.appliesProrrata,
    required this.prorrataPercentage,
    required this.debitoFiscal43,
    required this.cuotaTributaria,
    required this.impuestoAPagar90,
    required this.excedenteProximoMes60,
  });

  double get portalRoundingDiff =>
      SeniatFormat.round2(casilla36 - sumPrintedVatOnReceipts);

  factory Forma30Summary.calculate({
    required String periodKey,
    required List<InvoiceRecord> periodInvoices,
    required PeriodConfig config,
  }) {
    var c30 = 0.0;
    var c33 = 0.0;
    var c332 = 0.0;
    var c333 = 0.0;
    var sumPrintedVat = 0.0;
    var sumTotalFacturado = 0.0;
    var included = 0;
    var excluded = 0;

    for (final raw in periodInvoices) {
      final inv = raw.repairedFiscalAmounts();
      if (!inv.includeInDeclaration) {
        excluded++;
        continue;
      }
      included++;
      sumTotalFacturado += inv.totalAmount;

      if (inv.hasFiscalCreditRight) {
        c30 += inv.exemptAmount;
        c33 += inv.taxableBase16;
        c332 += inv.taxableBase31;
        c333 += inv.taxableBase8;
        sumPrintedVat += inv.totalVat;
      } else {
        // Compra de la empresa pero sin derecho a crédito fiscal -> va íntegra a Casilla 30
        c30 += inv.totalAmount;
      }
    }

    c30 = SeniatFormat.round2(c30);
    c33 = SeniatFormat.round2(c33);
    c332 = SeniatFormat.round2(c332);
    c333 = SeniatFormat.round2(c333);
    sumPrintedVat = SeniatFormat.round2(sumPrintedVat);
    sumTotalFacturado = SeniatFormat.round2(sumTotalFacturado);

    // El portal del SENIAT calcula el impuesto multiplicando la base total por la alícuota
    final c34 = SeniatFormat.round2(c33 * 0.16);
    final c342 = SeniatFormat.round2(c332 * 0.31);
    final c343 = SeniatFormat.round2(c333 * 0.08);

    final c35 = SeniatFormat.round2(c30 + c33 + c332 + c333);
    final c36 = SeniatFormat.round2(c34 + c342 + c343);

    final totalSales = config.salesTaxable16 + config.salesExempt;
    final hasProrrata = config.salesExempt > 0 && totalSales > 0;
    double prorrataPct = 100.0;
    double c70;
    double c37;

    if (hasProrrata) {
      final factor = config.salesTaxable16 / totalSales;
      prorrataPct = SeniatFormat.round2(factor * 100);
      c70 = 0.0;
      c37 = SeniatFormat.round2(c36 * factor);
    } else {
      c70 = c36;
      c37 = 0.0;
    }

    final c71 = SeniatFormat.round2(c70 + c37);
    final c20 = SeniatFormat.round2(config.previousMonthCredit);
    final c39 = SeniatFormat.round2(c71 + c20);

    // Autoliquidación opcional si el usuario cargó sus ventas del mes
    final debito43 = SeniatFormat.round2(config.salesTaxable16 * 0.16);
    double cuota = 0.0;
    double aPagar90 = 0.0;
    double nuevoExcedente60 = 0.0;

    if (debito43 >= c39) {
      cuota = SeniatFormat.round2(debito43 - c39);
      final net = SeniatFormat.round2(cuota - config.withholdings);
      aPagar90 = net > 0 ? net : 0.0;
    } else {
      nuevoExcedente60 = SeniatFormat.round2(c39 - debito43);
    }

    return Forma30Summary(
      periodKey: periodKey,
      includedInvoicesCount: included,
      excludedInvoicesCount: excluded,
      casilla30: c30,
      casilla33: c33,
      casilla34: c34,
      casilla332: c332,
      casilla342: c342,
      casilla333: c333,
      casilla343: c343,
      casilla35: c35,
      casilla36: c36,
      casilla70: c70,
      casilla37: c37,
      casilla71: c71,
      casilla20: c20,
      casilla39: c39,
      sumPrintedVatOnReceipts: sumPrintedVat,
      totalFacturadoIncluido: sumTotalFacturado,
      appliesProrrata: hasProrrata,
      prorrataPercentage: prorrataPct,
      debitoFiscal43: debito43,
      cuotaTributaria: cuota,
      impuestoAPagar90: aPagar90,
      excedenteProximoMes60: nuevoExcedente60,
    );
  }
}
