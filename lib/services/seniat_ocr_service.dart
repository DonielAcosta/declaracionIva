import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;

import '../models/tax_models.dart';

class ParsedReceiptDraft {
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
  final double totalAmount;
  final String rawText;
  final String extractionMethod;
  final List<InvoiceLineItem> lineItems;

  const ParsedReceiptDraft({
    required this.date,
    required this.invoiceNumber,
    required this.controlOrMachine,
    required this.merchantName,
    required this.merchantRif,
    required this.buyerName,
    required this.buyerIdOrRif,
    required this.exemptAmount,
    required this.taxableBase16,
    required this.vatAmount16,
    required this.totalAmount,
    required this.rawText,
    required this.extractionMethod,
    this.lineItems = const [],
  });

  bool get hasUsefulFiscalData =>
      totalAmount > 0 ||
      taxableBase16 > 0 ||
      exemptAmount > 0 ||
      vatAmount16 > 0 ||
      invoiceNumber.isNotEmpty ||
      merchantRif.isNotEmpty ||
      lineItems.isNotEmpty;
}

/// Analizador especializado en tickets de máquinas fiscales (Z1F, ZZP, etc.)
/// y facturas Serie B emitidas bajo normativa SENIAT en Venezuela.
class SeniatReceiptParser {
  /// Montos VE típicos + variantes que produce el OCR (espacios, puntos mal puestos).
  static final RegExp _amountRegex = RegExp(
    r'(\d{1,3}(?:[.\s]\d{3})+,\d{2}|\d{1,3}(?:\.\d{3})+\.\d{2}|\d{1,3}(?:\s\d{3})+,\d{2}|\d+[.,]\d{2}|\d{4,6}[.,]\d{2})',
  );

  static ParsedReceiptDraft parseText(
    String rawText, {
    String method = 'OCR Local SENIAT',
  }) {
    final normalized = _normalizeOcrText(rawText);
    final lines = normalized
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final date = _extractDate(normalized) ?? DateTime.now();
    final merchantName = _extractMerchantName(lines);
    final rifs = _extractRifs(lines, merchantName: merchantName);
    final merchantRif = rifs.$1;
    final buyerIdOrRif = rifs.$2;
    final buyerName = _extractBuyerName(lines);
    final invoiceNumber = SeniatFormat.repairThermalInvoiceNumber(
      _extractInvoiceNumber(lines, normalized),
    );
    final controlOrMachine = _extractControlOrMachine(normalized);

    double? exempt;
    double? bi16;
    double? iva16;
    double? total;
    double? subtotal;
    double sumExemptMarked = 0.0;
    double sumGravMarked = 0.0;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final upper = line.toUpperCase();
      if (_isForeignCurrencyLine(upper)) continue;

      // Solo sumar renglones de producto con (E)/(G), no pagos ni metadatos
      if (RegExp(r'\([EGAR]\)').hasMatch(upper) &&
          !_isJunkProductDescription(upper) &&
          !RegExp(
            r'\b(EFECTIVO|TARJETA|SUBTTL|TOTAL|EXENTO|BI\s*G|IVA)\b',
          ).hasMatch(upper)) {
        final v = _lastAmountInLineOrNext(lines, i);
        if (v != null && v >= 1) {
          if (upper.contains('(E)')) {
            sumExemptMarked += v;
          } else if (upper.contains('(G)')) {
            sumGravMarked += v;
          }
        }
      }

      if (RegExp(
            r'\b(EXENTO|BASE\s+EXENTA|COMPRAS?\s+NO\s+GRAVADAS?)\b',
          ).hasMatch(upper) &&
          !RegExp(r'\([EGAR]\)').hasMatch(upper) &&
          !RegExp(r'DESCRIPCI|GRAVADO|PRECIO').hasMatch(upper)) {
        exempt = _bestAmountOnOrNext(lines, i) ?? exempt;
      }

      // BI / IVA — incluye OCR deformado: "Bs IUA G %", "BI G16", "IUAG 16%"
      if (_looksLikeBiLine(upper)) {
        final filtered = _stripTaxRate16Tokens(line);
        if (_looksLikeIvaLine(upper) && filtered.length >= 2) {
          // Línea combinada Farmatodo: BI … IVA …
          bi16 = filtered[0];
          iva16 = filtered[1];
        } else if (filtered.isNotEmpty) {
          bi16 = filtered.last;
        } else {
          bi16 = _bestAmountOnOrNext(lines, i) ?? bi16;
        }
      }

      if (iva16 == null &&
          _looksLikeIvaLine(upper) &&
          !_looksLikeBiLine(upper)) {
        final filtered = _stripTaxRate16Tokens(line);
        if (filtered.isNotEmpty) {
          iva16 = filtered.last;
        } else {
          iva16 = _bestAmountOnOrNext(lines, i) ?? iva16;
        }
      }

      if (RegExp(r'\bSUB\s*TT?L\b|\bSUBTOTAL\b|\bBIOPAGO\b').hasMatch(upper)) {
        final v = _bestAmountOnOrNext(lines, i);
        if (v != null) {
          if (RegExp(r'\bBIOPAGO\b').hasMatch(upper)) {
            // Biopago = total cobrado
            total = total == null ? v : (v > total! ? v : total);
          } else {
            subtotal = v;
          }
        }
      }

      if (RegExp(
            r'\bTOTAL(\s+OPERACI[OÓ]N|\s+A\s+PAGAR|\s+FACTURA|\s+GENERAL)?\b',
          ).hasMatch(upper) &&
          !upper.contains('SUB') &&
          !upper.contains('ITEM') &&
          !upper.contains('ARTIC') &&
          !upper.contains('PROD')) {
        final v = _bestAmountOnOrNext(lines, i);
        if (v != null && v > 0) {
          total = total == null ? v : (v > total! ? v : total);
        }
      }
    }

    // Descartar BI/IVA que son alícuotas OCR (16,90 / 16,99 en vez de montos)
    if (bi16 != null && _looksLikeTaxRateAmount(bi16!)) bi16 = null;
    if (iva16 != null && _looksLikeTaxRateAmount(iva16!)) iva16 = null;
    if (bi16 != null && iva16 != null && !_biIvaPairPlausible(bi16!, iva16!)) {
      bi16 = null;
      iva16 = null;
    }

    // SUBTTL → BI solo si hay señal de gravamen (BI/IVA/(G)).
    // Si solo hay EXENTO (aunque el OCR lo trunque: 3.852 vs 7.883), NO usar SUBTTL como BI.
    if (bi16 == null && subtotal != null && subtotal >= 50) {
      final upperHint = normalized.toUpperCase();
      final taxableHints = RegExp(
        r'(\bBI\s*\(?\s*G|\bBL\s*\(?\s*G|\bIVA\s*\(?\s*G|\bBASE\s+IMPONIBLE|\(G\))',
      ).hasMatch(upperHint);
      final fullyExemptSub =
          exempt != null && (exempt! - subtotal).abs() <= 0.05;
      if (taxableHints && !fullyExemptSub) {
        bi16 = subtotal;
      }
    }

    // Si BI/IVA/TOTAL faltan o el OCR los etiquetó mal (IUA→IVA con monto de BI),
    // corregir con el par que cumpla iva ≈ bi × 16%.
    final inferred = _inferBiIvaTotalFromAmounts(
      normalized,
      lines,
      knownTotal:
          total ??
          (bi16 != null && iva16 != null
              ? SeniatFormat.round2(bi16! + iva16!)
              : null),
    );
    if (inferred.$1 != null && inferred.$2 != null) {
      final ib = inferred.$1!;
      final ii = inferred.$2!;
      final labeledOk =
          bi16 != null && iva16 != null && _biIvaPairPlausible(bi16!, iva16!);
      if (!labeledOk) {
        bi16 = ib;
        iva16 = ii;
      }
    } else {
      bi16 ??= inferred.$1;
      iva16 ??= inferred.$2;
    }
    total ??= inferred.$3;
    if (total == null && bi16 != null && iva16 != null) {
      total = SeniatFormat.round2(bi16! + iva16!);
    }

    // SUBTTL suele coincidir con el total de compras en tickets Suraki
    final sub = subtotal;
    final tot = total;
    if (tot == null && sub != null) {
      // Si ya hay BI≈SUBTTL e IVA, el total es BI+IVA (no el SUBTTL)
      if (bi16 != null &&
          iva16 != null &&
          (bi16! - sub).abs() <= _taxPairTolerance(sub)) {
        total = SeniatFormat.round2(bi16! + iva16!);
      } else if (bi16 != null &&
          (bi16! - sub).abs() <= _taxPairTolerance(sub)) {
        final iva = iva16 ?? SeniatFormat.round2(bi16! * 0.16);
        iva16 ??= iva;
        total = SeniatFormat.round2(bi16! + iva);
      } else {
        total = sub;
      }
    } else if (tot != null && sub != null && sub > tot) {
      total = sub;
    }

    final formaLibre = _extractFormaLibreItems(lines);
    final lineItems = formaLibre.isNotEmpty
        ? formaLibre
        : _extractLineItems(lines);

    final itemsExempt = lineItems
        .where((e) => e.taxCode == 'E')
        .fold<double>(0, (a, b) => a + b.amount);
    final itemsGrav = lineItems
        .where((e) => e.taxCode == 'G')
        .fold<double>(0, (a, b) => a + b.amount);

    var finalExempt = SeniatFormat.round2(
      exempt ??
          (itemsExempt > 0
              ? itemsExempt
              : (sumExemptMarked > 0 ? sumExemptMarked : 0.0)),
    );
    var finalBi16 = SeniatFormat.round2(
      bi16 ??
          (itemsGrav > 0
              ? itemsGrav
              : (sumGravMarked > 0 ? sumGravMarked : 0.0)),
    );
    var finalIva16 = SeniatFormat.round2(iva16 ?? 0.0);

    if (finalBi16 > 0 && finalIva16 == 0) {
      finalIva16 = SeniatFormat.round2(finalBi16 * 0.16);
    } else if (finalIva16 > 0 &&
        finalBi16 == 0 &&
        !(total != null && total > 0 && (finalIva16 - total).abs() <= 0.05)) {
      // No derivar la base si el "IVA" en realidad es el total de la factura.
      finalBi16 = SeniatFormat.round2(finalIva16 / 0.16);
    }

    // Ticket 100% exento (Suraki): EXENTO ≈ TOTAL y sin BI
    var finalTotal = SeniatFormat.round2(total ?? 0.0);
    if (finalTotal == 0) {
      if (finalExempt > 0 && finalBi16 == 0) {
        finalTotal = finalExempt;
      } else {
        finalTotal = SeniatFormat.round2(finalExempt + finalBi16 + finalIva16);
      }
    }

    // Si el total OCR quedó truncado (883,39) pero ítems/exento suman ~7.883, corregir
    final itemsSum = SeniatFormat.round2(itemsExempt + itemsGrav);
    if (itemsSum > 100 &&
        (finalTotal < 1 ||
            itemsSum > finalTotal * 1.5 ||
            finalTotal < itemsSum * 0.5)) {
      if (finalExempt < itemsExempt) finalExempt = itemsExempt;
      if (finalBi16 < itemsGrav) {
        finalBi16 = itemsGrav;
        if (finalIva16 == 0 && itemsGrav > 0) {
          finalIva16 = SeniatFormat.round2(finalBi16 * 0.16);
        }
      }
      if (itemsGrav == 0 && itemsExempt > 0) {
        finalExempt = itemsExempt;
        finalBi16 = 0;
        finalIva16 = 0;
        finalTotal = itemsExempt;
      } else {
        final labeledTotal = total;
        if (labeledTotal != null &&
            labeledTotal >= itemsSum * 0.95 &&
            labeledTotal <= itemsSum * 1.2) {
          finalTotal = labeledTotal;
        } else {
          finalTotal = SeniatFormat.round2(
            finalExempt + finalBi16 + finalIva16,
          );
          // Tickets donde TOTAL = suma de bases sin IVA aparte
          if (labeledTotal != null && (labeledTotal - itemsSum).abs() < 1.0) {
            finalTotal = labeledTotal;
          } else if (itemsSum > finalTotal) {
            finalTotal = itemsSum;
          }
        }
      }
    }

    // Suraki típico: EXENTO ≈ TOTAL y sin BI — solo si no contradice ítems leídos
    final labeledExempt = exempt;
    final labeledTotalFinal = total;
    if (labeledExempt != null &&
        labeledTotalFinal != null &&
        (labeledExempt - labeledTotalFinal).abs() < 0.05 &&
        finalBi16 == 0) {
      final itemsCheck = SeniatFormat.round2(itemsExempt + itemsGrav);
      // Si los ítems suman mucho más, el rótulo OCR está truncado (883 vs 7.883)
      if (itemsCheck < 1 || labeledTotalFinal >= itemsCheck * 0.85) {
        finalExempt = SeniatFormat.round2(labeledExempt);
        finalTotal = SeniatFormat.round2(labeledTotalFinal);
        finalIva16 = 0;
      }
    }

    // Si hay BI+IVA pero el TOTAL es mayor → el resto es exento (Suraki mixto)
    if (finalTotal > 0 &&
        finalBi16 > 0 &&
        finalIva16 > 0 &&
        finalExempt < 0.01) {
      final gravSum = SeniatFormat.round2(finalBi16 + finalIva16);
      final residual = SeniatFormat.round2(finalTotal - gravSum);
      final expectBi = finalTotal / 1.16;
      final baseLooksFullyTaxed = finalBi16 >= expectBi * 0.85;
      final exemptHint =
          itemsExempt > 0 ||
          RegExp(r'\bEXENTO\b|\(E\)').hasMatch(normalized.toUpperCase());
      // El hueco solo es exento si el ticket lo indica, o si la base ya es
      // casi todo el total (Suraki mixto). Una base parcial de pocos (G)
      // no debe inventar un exento grande.
      if (residual >= 1.0 &&
          residual <= finalTotal * 0.6 &&
          (exemptHint || baseLooksFullyTaxed)) {
        finalExempt = residual;
      }
    }

    final upperAll = normalized.toUpperCase();
    final hasTaxableSignal =
        itemsGrav > 0 ||
        sumGravMarked > 0 ||
        RegExp(
          r'(\bBI\s*\(?\s*G|\bBL\s*\(?\s*G|\bIVA\s*\(?\s*G|\bBASE\s+IMPONIBLE|\(G\))',
        ).hasMatch(upperAll);
    final hasExemptSignal =
        labeledExempt != null ||
        itemsExempt > 0 ||
        RegExp(r'\bEXENTO\b|\(E\)').hasMatch(upperAll);

    // Ticket 100% exento (Suraki): sin BI/IVA reales.
    // Si el OCR truncó EXENTO (3.852,28) pero TOTAL/SUBTTL es 7.883,39 → casilla 30 = total.
    if (!hasTaxableSignal &&
        (hasExemptSignal || finalExempt > 0) &&
        finalTotal > 0) {
      // Rótulos fiscales mandan sobre suma parcial de ítems
      final labelCandidates = <double>[
        finalTotal,
        if (subtotal != null && subtotal! > 0) subtotal!,
        if (labeledExempt != null && labeledExempt! > 0) labeledExempt!,
      ]..sort();
      final fromLabels = labelCandidates.isEmpty
          ? 0.0
          : SeniatFormat.round2(labelCandidates.last);
      // Si EXENTO OCR quedó corto vs TOTAL/SUBTTL, usar el mayor rótulo
      if (fromLabels > 0) {
        finalExempt = fromLabels;
        // Solo subir con ítems si superan claramente el rótulo (rótulo truncado)
        if (itemsExempt > fromLabels * 1.05) {
          finalExempt = SeniatFormat.round2(itemsExempt);
        }
      } else if (itemsExempt > finalExempt) {
        finalExempt = SeniatFormat.round2(itemsExempt);
      }
      finalTotal = finalExempt;
      finalBi16 = 0;
      finalIva16 = 0;
    } else if (finalTotal > 0 &&
        finalBi16 < 0.01 &&
        finalIva16 < 0.01 &&
        finalExempt < 0.01) {
      // Solo TOTAL leído → desglose 16% (crédito fiscal)
      finalBi16 = SeniatFormat.round2(finalTotal / 1.16);
      finalIva16 = SeniatFormat.round2(finalTotal - finalBi16);
    }

    final aligned = _alignFullyTaxedTotal(
      bi: finalBi16,
      iva: finalIva16,
      exempt: finalExempt,
      total: finalTotal,
      itemsExempt: itemsExempt,
      hasTaxableSignal: hasTaxableSignal,
    );
    finalBi16 = aligned.$1;
    finalIva16 = aligned.$2;

    final reconciledExempt = SeniatFormat.impliedExemptIfInconsistent(
      exempt: finalExempt,
      taxableBase16: finalBi16,
      vatAmount16: finalIva16,
      total: finalTotal,
    );
    if (reconciledExempt != null) finalExempt = reconciledExempt;

    final returnedItems = _formalProductFallback(
      lines,
      _defaultGeneralRate(
        lineItems,
        exempt: finalExempt,
        taxableBase: finalBi16,
      ),
      taxableBase: finalBi16,
    );

    return ParsedReceiptDraft(
      date: date,
      invoiceNumber: invoiceNumber,
      controlOrMachine: controlOrMachine,
      merchantName: merchantName,
      merchantRif: merchantRif,
      buyerName: buyerName,
      buyerIdOrRif: buyerIdOrRif,
      exemptAmount: finalExempt,
      taxableBase16: finalBi16,
      vatAmount16: finalIva16,
      totalAmount: finalTotal,
      rawText: normalized,
      extractionMethod: method,
      lineItems: returnedItems,
    );
  }

  /// Al abrir la app, corrige una factura ya guardada: pie fiscal, número,
  /// comercio que salió como dirección y artículos basura si el OCR crudo
  /// vuelve a leerse con sumas que cierran el pie.
  static InvoiceRecord repairStoredInvoice(InvoiceRecord invoice) {
    final fixed = invoice.repairedFiscalAmounts();
    final raw = fixed.rawOcrText?.trim() ?? '';
    final merchantBad = _merchantLooksLikeAddress(fixed.merchantName);
    final itemsBad = _storedItemsNeedRepair(fixed.lineItems);
    if (!merchantBad && !itemsBad) return fixed;

    final parsed = raw.length >= 20 ? parseText(raw) : null;
    var merchant = fixed.merchantName;
    if (merchantBad &&
        parsed != null &&
        parsed.merchantName.trim().isNotEmpty &&
        !_merchantLooksLikeAddress(parsed.merchantName)) {
      merchant = parsed.merchantName.trim();
    }

    var items = fixed.lineItems;
    if (itemsBad &&
        parsed != null &&
        _parsedItemsMatchFooter(parsed.lineItems, fixed)) {
      items = parsed.lineItems;
    } else if (itemsBad) {
      items = _cleanStoredItems(fixed.lineItems);
    }

    if (merchant == fixed.merchantName &&
        _sameStoredItems(items, fixed.lineItems)) {
      return fixed;
    }
    return fixed.copyWith(merchantName: merchant, lineItems: items);
  }

  static bool _merchantLooksLikeAddress(String name) {
    final u = name.toUpperCase();
    if (u.contains('@') ||
        RegExp(r'\b(GMAIL|HOTMAIL|TELEFON|TEL[EÉ]F)\b').hasMatch(u)) {
      return true;
    }
    final digits = RegExp(r'\d').allMatches(name).length;
    final letters = RegExp(r'[A-ZÁÉÍÓÚÑ]').allMatches(u).length;
    if (digits >= 6 && letters < 12) return true;
    if (RegExp(r'^S[EI]N[I1L]AT$').hasMatch(u.trim())) return true;
    if (RegExp(r'^GRUPO\s+TOTAL\b').hasMatch(u)) return true;
    if (RegExp(r'SURAKI|FARMATODO|RESTAURANTE|C\.A\.|S\.A\.').hasMatch(u)) {
      return false;
    }
    return RegExp(
      r'\b(LOCAL|SECTOR|CALLE|AVENIDA|AV\.|CASA|DOCUMENTO|CAJERO)\b',
    ).hasMatch(u);
  }

  static bool _storedItemsNeedRepair(List<InvoiceLineItem> items) {
    for (final item in items) {
      final d = item.description.trim();
      if (d.isEmpty) return true;
      if (RegExp(r'\bBs\b', caseSensitive: false).hasMatch(d)) return true;
      if (RegExp(r'\(\s*,').hasMatch(d)) return true;
      final letters = d
          .replaceAll(RegExp(r'[^A-Za-zÁÉÍÓÚáéíóúñÑ]'), '')
          .toUpperCase();
      if (letters == 'X' || letters == 'BS' || letters == 'XBS') return true;
      if (RegExp(r'\bAMANDO\b').hasMatch(d.toUpperCase())) return true;
    }
    return false;
  }

  static bool _parsedItemsMatchFooter(
    List<InvoiceLineItem> items,
    InvoiceRecord invoice,
  ) {
    if (items.isEmpty) return false;
    final gravado = SeniatFormat.round2(
      items
          .where((e) => e.taxCode == 'G')
          .fold<double>(0, (a, b) => a + b.amount),
    );
    final exento = SeniatFormat.round2(
      items
          .where((e) => e.taxCode == 'E')
          .fold<double>(0, (a, b) => a + b.amount),
    );
    final unmarked = items.where((e) => e.taxCode != 'G' && e.taxCode != 'E');
    if (unmarked.isEmpty) {
      final biOk =
          invoice.taxableBase16 < 0.01 ||
          (gravado - invoice.taxableBase16).abs() <= 1.5;
      final exOk =
          invoice.exemptAmount < 0.01 ||
          (exento - invoice.exemptAmount).abs() <= 1.5;
      return biOk && exOk && (gravado + exento) > 0;
    }
    final sum = SeniatFormat.round2(
      items.fold<double>(0, (a, b) => a + b.amount),
    );
    final target = SeniatFormat.round2(
      invoice.exemptAmount + invoice.taxableBase16,
    );
    return target > 0 && (sum - target).abs() <= 1.5;
  }

  static List<InvoiceLineItem> _cleanStoredItems(List<InvoiceLineItem> items) {
    final out = <InvoiceLineItem>[];
    for (final item in items) {
      var d = item.description.replaceAll(
        RegExp(r'\bBs\.?\b', caseSensitive: false),
        ' ',
      );
      d = d.replaceAll(RegExp(r'\([^)]*\)'), ' ');
      d = d.replaceAll(RegExp(r'[()]'), ' ');
      d = d
          .split(RegExp(r'\s+'))
          .where((p) => RegExp(r'[A-Za-zÁÉÍÓÚáéíóúñÑ0-9]').hasMatch(p))
          .join(' ')
          .trim();
      final letters = d
          .replaceAll(RegExp(r'[^A-Za-zÁÉÍÓÚáéíóúñÑ]'), '')
          .toUpperCase();
      if (d.isEmpty || letters == 'X' || letters == 'BS' || letters == 'XBS') {
        continue;
      }
      out.add(d == item.description ? item : item.copyWith(description: d));
    }
    return out;
  }

  static bool _sameStoredItems(
    List<InvoiceLineItem> a,
    List<InvoiceLineItem> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].description != b[i].description) return false;
      if ((a[i].amount - b[i].amount).abs() > 0.001) return false;
      if (a[i].taxCode != b[i].taxCode) return false;
    }
    return true;
  }

  /// Si el IVA quedó igual al total, o la base es solo una parte de los ítems
  /// marcados (G), reconstruye base e IVA desde el total cuando la factura
  /// es 100% gravada al 16%.
  static (double, double) _alignFullyTaxedTotal({
    required double bi,
    required double iva,
    required double exempt,
    required double total,
    required double itemsExempt,
    required bool hasTaxableSignal,
  }) {
    if (total <= 50 || exempt >= 1 || itemsExempt >= 1) return (bi, iva);
    final expectBi = total / 1.16;
    final ratio = expectBi > 0 && bi > 0 ? bi / expectBi : 0.0;
    final biFar = bi <= 0 || ratio < 0.85 || ratio > 1.15;
    final pairOk = bi > 0 && _biIvaPairPlausible(bi, iva);
    final labeledSum = bi + iva + exempt;
    final sumOk = (labeledSum - total).abs() <= _taxPairTolerance(total);
    if (pairOk && sumOk) return (bi, iva);
    // Par BI/IVA creíble y mayor que un TOTAL truncado: no achicar la base.
    if (pairOk && labeledSum > total + _taxPairTolerance(labeledSum)) {
      return (bi, iva);
    }
    final ivaIsTotal = iva > 0 && (iva - total).abs() <= 0.05;
    final partialBase =
        hasTaxableSignal &&
        biFar &&
        labeledSum + _taxPairTolerance(total) < total;
    if (ivaIsTotal || partialBase) {
      final newBi = SeniatFormat.round2(expectBi);
      return (newBi, SeniatFormat.round2(total - newBi));
    }
    return (bi, iva);
  }

  /// En un ticket sin exentos, un renglón sin marca sigue siendo alícuota general.
  static List<InvoiceLineItem> _defaultGeneralRate(
    List<InvoiceLineItem> items, {
    required double exempt,
    required double taxableBase,
  }) {
    if (exempt >= 1 || taxableBase <= 0) return items;
    if (items.any((e) => e.taxCode == 'E')) return items;
    if (items.every((e) => e.taxCode.isNotEmpty)) return items;
    return [
      for (final item in items)
        if (item.taxCode.isEmpty) item.copyWith(taxCode: 'G') else item,
    ];
  }

  /// Limpia basura típica del OCR de tickets térmicos.
  static String _normalizeOcrText(String raw) {
    var t = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Espacios raros / no-break
    t = t.replaceAll(RegExp(r'[\u00A0\u2000-\u200B\u202F\uFEFF]'), ' ');
    // "8 617,29" o "8. 617,29" → "8.617,29"
    t = t.replaceAllMapped(
      RegExp(r'(\d{1,3})\s*[.\s]\s*(\d{3})\s*,\s*(\d{2})'),
      (m) => '${m[1]}.${m[2]},${m[3]}',
    );
    // "8617 , 29" → "8617,29"
    t = t.replaceAllMapped(
      RegExp(r'(\d+)\s*,\s*(\d{2})\b'),
      (m) => '${m[1]},${m[2]}',
    );
    // "Bs." / "BS" pegados
    t = t.replaceAllMapped(RegExp(r'\bB[sS]\.?\s*'), (_) => 'Bs ');
    // Colapsar espacios múltiples en cada línea (conservar saltos)
    t = t
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .join('\n');
    return t;
  }

  static final RegExp _totalsKeyword = RegExp(
    r'\b(TOTAL|SUBTTL|SUBTOTAL|BI\s*\(?\s*G|BASE\s+IMPONIBLE|IVA\s*\(?\s*G|I\.?V\.?A|EXENTO|BASE\s+EXENTA|EFECTIVO|TARJETA|CAMBIO|PAGO|SENIAT|FACTURA|FECHA|HORA|RIF|CLIENTE|RAZON\s+SOCIAL|CAJERO|CAJA|NRO\.?\s*CONTROL|CONTROL\s*N|AFILIACI|COD\.?\s*AFIL|RECIBO|GRACIAS|VISITA|WWW\.|HTTP)\b',
    caseSensitive: false,
  );

  /// OCR deforma "BI G" → "BL G", "B1 G", "IUA G"; Suraki `BI(G)`.
  static bool _looksLikeBiLine(String upper) {
    return RegExp(
      r'(B[\.\s]*[I1L]\s*\(?\s*G\)?|BI\s*\(?\s*G\)?|BL\s*\(?\s*[G6]\)?|B1\s*\(?\s*G|BASE\s+IMPONIBLE|BASE\s+GRAVADA|AL[IÍ]CUOTA\s+GENERAL)',
      caseSensitive: false,
    ).hasMatch(upper);
  }

  static bool _isForeignCurrencyLine(String upper) {
    return RegExp(
      r'(\bUSD\b|US\$|D[OÓ]LAR|TASA\s+BCV|\bBCV\b|\$)',
    ).hasMatch(upper);
  }

  static bool _looksLikeIvaLine(String upper) {
    // "Monto del impuesto según alícuota 16%" en facturas de forma libre.
    if (RegExp(r'IMPUESTO\s+SEG').hasMatch(upper)) return true;
    // "según el Art. de la ley del IVA" es una nota, no el impuesto.
    if (RegExp(r'\b(LEY|ART[IÍ]CULO|EXPRES)\b').hasMatch(upper)) return false;
    // Solo IVA real — no "IUA" (OCR de BI), que se resuelve por inferencia 16%.
    return RegExp(
      r'(IVA\s*\(?\s*[G6]\)?|I\.?\s*V\.?\s*A|1VA\s*\(?\s*G)',
      caseSensitive: false,
    ).hasMatch(upper);
  }

  /// Líneas de impuesto/cierre mal leídas que NO son productos.
  static bool _looksLikeTaxSummaryGarbage(String upper) {
    if (_looksLikeBiLine(upper) || _looksLikeIvaLine(upper)) return true;
    // "Bs IUA G %", "IUAG", OCR de BI/IVA deformado
    if (RegExp(
      r'(I\.?\s*U\.?\s*A\.?\s*G|IUAG|IUA\s*G|BS\.?\s*[I1]U?A)',
      caseSensitive: false,
    ).hasMatch(upper)) {
      return true;
    }
    // "G 16 %", "16,00%" sin SKU de producto
    if (upper.contains('%') &&
        !RegExp(r'\([EGAR]\)').hasMatch(upper) &&
        !RegExp(r'^\d{6,}').hasMatch(upper)) {
      return true;
    }
    return false;
  }

  /// Descripciones basura que el OCR confunde con productos.
  static bool _isJunkProductDescription(String upper) {
    if (_looksLikeTaxSummaryGarbage(upper)) return true;
    if (RegExp(
      r'\b(EFECTIVO|TARJETA|CAMBIO|BIOPAGO|CREDITO|D[EÉ]BITO|TRAN\.?\s*BANCARIA|TRANSFERENCIA|PAGO\s+MOVIL|SUB\s*TT?L|SUBTOTAL|NRO\.?\s*PROD|NRO\.?\s*ITEMS?|ITEMS?\s*:|PROD\s*:|CAJERO|SENIAT|VOUCHER|AUTORIZ|VENDEDOR|EMITIDO\s+POR)\b',
    ).hasMatch(upper)) {
      return true;
    }
    if (RegExp(r'^\s*TOTAL\b').hasMatch(upper)) return true;
    if (RegExp(r'^BS\.?\s*[?.]*$').hasMatch(upper)) return true;
    if (RegExp(r'^(BS\.?\s*)?\d').hasMatch(upper)) return false;
    if (!RegExp(r'[A-ZÁÉÍÓÚÑ]{3,}').hasMatch(upper) &&
        !RegExp(r'\d+[.,]\d{2}').hasMatch(upper)) {
      return true;
    }
    return false;
  }

  /// Línea de totales/pago (no producto). No detiene el escaneo global.
  static bool _isFiscalSummaryLine(String upper) {
    if (RegExp(r'\([EGAR]\)').hasMatch(upper) &&
        RegExp(r'[A-ZÁÉÍÓÚÑ]{4,}').hasMatch(upper) &&
        !_looksLikeTaxSummaryGarbage(upper) &&
        !RegExp(
          r'\b(EFECTIVO|TARJETA|SUBTTL|TOTAL|EXENTO)\b',
        ).hasMatch(upper)) {
      return false; // producto real con (E)/(G)
    }
    if (_isJunkProductDescription(upper)) return true;
    if (_looksLikeTaxSummaryGarbage(upper)) return true;
    return RegExp(
      r'(TOTAL|SUBTTL|SUBTOTAL|BI\s*G|BL\s*G|B\.?\s*I\.?\s*G|BASE\s+IMPONIBLE|IVA\s*G|I\.?\s*V\.?\s*A|IUA|EXENTO\b|EXENTA\b|IGTF|DESCUENTO|EFECTIVO|TARJETA|CAMBIO|BIOPAGO|CREDITO|TRAN\.?\s*BANCARIA|TRANSFERENCIA|PAGO|NRO\.?\s*PROD|NRO\.?\s*ITEMS?|ITEMS?\b)',
      caseSensitive: false,
    ).hasMatch(upper);
  }

  static double _taxPairTolerance(double bi) {
    final pct = bi * 0.004; // 0,4% — evita emparejar precios de productos
    return pct > 1.5 ? pct : 1.5;
  }

  /// Cuando el OCR no etiqueta BI/IVA/TOTAL, busca montos con relación ~16%.
  static (double?, double?, double?) _inferBiIvaTotalFromAmounts(
    String fullText,
    List<String> lines, {
    double? knownTotal,
  }) {
    final fiscalAmounts = <double>[];
    final allAmounts = <double>[];
    for (final line in lines) {
      final vals = _stripTaxRate16Tokens(line);
      if (vals.isEmpty) continue;
      allAmounts.addAll(vals);
      final upper = line.toUpperCase();
      if (_looksLikeTaxSummaryGarbage(upper) ||
          _looksLikeBiLine(upper) ||
          _looksLikeIvaLine(upper) ||
          RegExp(r'\b(TOTAL|BIOPAGO|SUB\s*TT?L|SUBTOTAL)\b').hasMatch(upper)) {
        fiscalAmounts.addAll(vals);
      }
    }

    // Preferir montos de líneas fiscales; si no hay, usar todos (≥ 50 Bs).
    final pool =
        (fiscalAmounts.isNotEmpty ? fiscalAmounts : allAmounts)
            .where((a) => a >= 50)
            .toSet()
            .toList()
          ..sort();
    if (pool.isEmpty && knownTotal == null) return (null, null, null);

    double? bi;
    double? iva;
    double? total;

    (double, double)? bestPair;
    var bestScore = -1.0;

    void considerPair(double a, double b) {
      final larger = a >= b ? a : b;
      final smaller = a >= b ? b : a;
      final expect = SeniatFormat.round2(larger * 0.16);
      if ((expect - smaller).abs() > _taxPairTolerance(larger)) return;
      // Si conocemos TOTAL, el par no debe superarlo (puede sobrar exento)
      if (knownTotal != null && larger + smaller > knownTotal + 2) return;
      final sum = larger + smaller;
      final score = knownTotal != null
          ? (knownTotal -
                (knownTotal - sum).abs()) // preferir suma cercana al total
          : sum;
      if (score > bestScore) {
        bestScore = score;
        bestPair = (larger, smaller);
      }
    }

    final searchPools = <List<double>>[
      if (pool.isNotEmpty) pool,
      allAmounts.where((a) => a >= 50).toSet().toList()..sort(),
    ];

    for (final candidates in searchPools) {
      for (var i = 0; i < candidates.length; i++) {
        for (var j = i + 1; j < candidates.length; j++) {
          considerPair(candidates[i], candidates[j]);
        }
      }
      if (bestPair != null) break;
    }

    if (bestPair != null) {
      bi = bestPair!.$1;
      iva = bestPair!.$2;
    }

    final searchTotals = allAmounts.where((a) => a >= 50).toSet().toList()
      ..sort();

    if (bi != null && iva != null) {
      final sum = SeniatFormat.round2(bi + iva);
      if (knownTotal != null && knownTotal >= sum - 1) {
        total = knownTotal;
      } else {
        for (final a in searchTotals.reversed) {
          if ((a - sum).abs() <= _taxPairTolerance(sum)) {
            total = a;
            break;
          }
        }
        total ??= searchTotals.isNotEmpty && searchTotals.last >= sum
            ? searchTotals.last
            : sum;
      }
    } else {
      final upper = fullText.toUpperCase();
      if (knownTotal != null) {
        total = knownTotal;
      } else if (searchTotals.isNotEmpty &&
          (upper.contains('TOTAL') || upper.contains('BIOPAGO'))) {
        total = searchTotals.last;
      }
    }

    return (bi, iva, total);
  }

  /// Elige el monto más plausible de la línea (evita 883,39 cuando existe 7.883,39).
  static double? _bestAmountOnOrNext(List<String> lines, int index) {
    final candidates = <double>[..._stripTaxRate16Tokens(lines[index])];
    if (index + 1 < lines.length) {
      final nextUpper = lines[index + 1].toUpperCase();
      if (!RegExp(
            r'\b(BI|IVA|TOTAL|EXENTO|BASE|IMPUESTO|AL[IÍ]CUOTA|EFECTIVO|TARJETA|CAMBIO)\b',
          ).hasMatch(nextUpper) &&
          !_isForeignCurrencyLine(nextUpper)) {
        candidates.addAll(_stripTaxRate16Tokens(lines[index + 1]));
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort();
    return candidates.last;
  }

  /// Palabras de producto que el OCR deforma por una o dos letras.
  static const List<String> _productWords = [
    'CHAMPINON',
    'FAMILIAR',
    'INDIVIDUAL',
    'CERVEZA',
    'MOCTEZUMA',
    'REFRESCO',
    'ENVASE',
    'JAMON',
    'MAIZ',
    'NEGRA',
    'POLAR',
    'PLATO',
    'POLLO',
    'PIZZA',
    'PEPSI',
    'TOBO',
  ];

  static final RegExp _preludeQty = RegExp(
    r'^(\d+(?:[.,]\d+)?)\s*[xX×]\s*Bs\.?\s*(\d{1,3}(?:\.\d{3})*,\d{2}|\d+,\d{2})\s*$',
    caseSensitive: false,
  );

  /// Tabla de forma libre: cantidad, descripción en varias líneas y precio en Bs.
  static List<InvoiceLineItem> _extractFormaLibreItems(List<String> lines) {
    final hasHeader =
        lines.any(
          (l) => RegExp(r'DESCRIPCI', caseSensitive: false).hasMatch(l),
        ) &&
        lines.any(
          (l) => RegExp(r'\bPRECIO\b', caseSensitive: false).hasMatch(l),
        );
    if (!hasHeader) return const [];

    final amount = r'(\d{1,3}(?:\.\d{3})+,\d{2}|\d+,\d{2})';
    final row = RegExp('^(\\d{1,3})\\s+(.+?)\\s+$amount(?:\\s+$amount)?\\s*\$');
    final items = <InvoiceLineItem>[];
    final details = <String>[];
    InvoiceLineItem? current;
    var inTable = false;

    void flush() {
      if (current == null) return;
      var description = current!.description;
      if (details.isNotEmpty) {
        description = '$description ${details.join(' ')}'.trim();
        details.clear();
      }
      items.add(
        description == current!.description
            ? current!
            : current!.copyWith(description: description),
      );
      current = null;
    }

    for (final line in lines) {
      final trimmed = line.trim();
      final upper = trimmed.toUpperCase();
      if (RegExp(r'\bDESCRIPCI').hasMatch(upper)) {
        inTable = true;
        continue;
      }
      if (!inTable) continue;
      if (RegExp(
        r'\b(SUBTOTAL|BASE\s+IMPONIBLE|MONTO\s+TOTAL|IMPUESTO|USD|SEG[UÚ]N|ART[IÍ]CULO|FIRMA|IMPRESOR|BCV)\b',
      ).hasMatch(upper)) {
        flush();
        break;
      }
      if (_isTableHeaderLine(upper)) continue;

      final match = row.firstMatch(trimmed);
      if (match != null) {
        flush();
        final qty = double.tryParse(match.group(1)!) ?? 1;
        final desc = _sanitizeDescription(match.group(2)!);
        if (desc.isEmpty) continue;
        final unit = SeniatFormat.parseAmount(match.group(3)!);
        final total = match.group(4) == null
            ? unit
            : SeniatFormat.parseAmount(match.group(4)!);
        current = InvoiceLineItem(
          description: desc,
          quantity: qty <= 0 ? 1 : qty,
          unitPrice: unit,
          amount: total,
          taxCode: 'G',
        );
        continue;
      }
      if (current != null && trimmed.length > 2) {
        final detail = _sanitizeDescription(trimmed);
        if (detail.length >= 3) details.add(detail);
      }
    }
    flush();
    return items.length >= 1 ? items : const [];
  }

  /// Extrae productos. Soporta Farmatodo en una línea o con el monto debajo,
  /// y el ticket de restaurante (Grupo Bonobo): cantidad `6x Bs …`, código
  /// PLAT41/CERV08 y el monto en `.... (G)`.
  static List<InvoiceLineItem> _extractLineItems(List<String> lines) {
    final items = <InvoiceLineItem>[];
    double? pendQty;
    double? pendUnit;
    var pendQtyAt = -1;
    var pendTax = '';
    final pendDesc = <String>[];

    void clearPending() {
      pendQty = null;
      pendUnit = null;
      pendQtyAt = -1;
      pendTax = '';
      pendDesc.clear();
    }

    void addItem(InvoiceLineItem item) {
      final finished = _applyQtyOverride(item, pendQty, pendUnit);
      clearPending();
      if (_isValidProductItem(finished)) items.add(finished);
    }

    int absorb(InvoiceLineItem parsed, int index) {
      var tax = parsed.taxCode.isNotEmpty ? parsed.taxCode : pendTax;
      var next = index;
      if (tax.isEmpty &&
          index + 1 < lines.length &&
          _isTaxAmountContinuation(lines[index + 1])) {
        tax = _taxOnLine(lines[index + 1]);
        next = index + 1;
      }
      addItem(tax == parsed.taxCode ? parsed : parsed.copyWith(taxCode: tax));
      return next;
    }

    for (var i = 0; i < lines.length; i++) {
      if (pendQtyAt >= 0 && i - pendQtyAt > 4) {
        pendQty = null;
        pendUnit = null;
        pendQtyAt = -1;
      }

      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final upper = line.toUpperCase();

      if (_isPreludeQtyLine(line) && pendDesc.isEmpty) {
        final m = _preludeQty.firstMatch(line);
        if (m != null) {
          final q = SeniatFormat.parseAmount(m.group(1)!);
          pendQty = q <= 0 ? 1 : q;
          pendUnit = SeniatFormat.parseAmount(m.group(2)!);
          pendQtyAt = i;
        }
        continue;
      }

      if (_isSkuOnlyLine(line)) {
        pendDesc.clear();
        pendTax = '';
        continue;
      }

      if (_isNonMerchantLine(upper) ||
          _isFiscalSummaryLine(upper) ||
          _isAddressOrMetaLine(upper) ||
          _isTableHeaderLine(upper)) {
        if (_isFiscalSummaryLine(upper)) clearPending();
        continue;
      }

      final continuesItem =
          pendDesc.isNotEmpty &&
          (_isTaxAmountContinuation(line) ||
              _isAmountOnlyLine(line) ||
              _isQtyDetailLine(line));
      if (continuesItem) {
        if (_deferAmountToNextLine(line, i, lines)) continue;
        final parsed = _tryParseItemLine(
          line,
          fallbackDescription: pendDesc.join(' '),
        );
        if (parsed != null) {
          i = absorb(parsed, i);
        } else {
          clearPending();
        }
        continue;
      }

      if (pendDesc.isNotEmpty && _isWeakAmountLine(line)) {
        if (_deferAmountToNextLine(line, i, lines)) continue;
        final parsed = _tryParseItemLine(
          line,
          fallbackDescription: pendDesc.join(' '),
        );
        if (parsed != null) {
          i = absorb(parsed, i);
          continue;
        }
      }

      if (_isJunkProductDescription(upper)) continue;

      final parsed = _tryParseItemLine(line);
      if (parsed != null && _descriptionUsable(parsed.description)) {
        final tax = parsed.taxCode.isNotEmpty ? parsed.taxCode : pendTax;
        addItem(tax == parsed.taxCode ? parsed : parsed.copyWith(taxCode: tax));
        continue;
      }

      final fragment = _sanitizeDescription(line);
      if (_descriptionUsable(fragment) && _amountSoon(lines, i)) {
        pendDesc
          ..clear()
          ..add(fragment);
        final tax = _taxOnLine(line);
        if (tax.isNotEmpty) pendTax = tax;
      }
    }

    return items;
  }

  static bool _isPreludeQtyLine(String line) =>
      _preludeQty.hasMatch(line.trim());

  static bool _isQtyDetailLine(String line) {
    return RegExp(
      r'\d\s*(?:KG|UND|UN)?\s*[xX×]\s*(?:Bs\.?\s*)?\d',
      caseSensitive: false,
    ).hasMatch(line);
  }

  /// El renglón trae cantidad × precio unitario y el total real está en la
  /// línea siguiente (`8,41 x Bs 97,18` y debajo `Bs 817,31`).
  static bool _deferAmountToNextLine(
    String line,
    int index,
    List<String> lines,
  ) {
    if (index + 1 >= lines.length || !_isAmountOnlyLine(lines[index + 1])) {
      return false;
    }
    final nextAmounts = _allAmountsInLine(lines[index + 1]);
    if (nextAmounts.isEmpty) return false;
    final next = nextAmounts.last;
    final qtyPrice = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(?:KG|UND|UN|X)?\s*[xX×]\s*(?:Bs\.?\s*)?(\d{1,3}(?:\.\d{3})*,\d{2}|\d+[.,]\d{2})',
      caseSensitive: false,
    ).firstMatch(line);
    if (qtyPrice == null) return false;
    final q = SeniatFormat.parseAmount(qtyPrice.group(1)!);
    final u = SeniatFormat.parseAmount(qtyPrice.group(2)!);
    if (q <= 0 || u <= 0) return false;
    final expected = SeniatFormat.round2(q * u);
    return (expected - next).abs() <= 1.0 && (u - next).abs() > 0.5;
  }

  static bool _isWeakAmountLine(String line) {
    if (!_amountRegex.hasMatch(line)) return false;
    if (_isFiscalSummaryLine(line.toUpperCase())) return false;
    return !_descriptionUsable(_sanitizeDescription(line));
  }

  /// `(5,18 15,25)` es una nota, no el total del renglón. `(G)` y `(E)` se quedan.
  static String _withoutInlinePriceNotes(String line) {
    return line.replaceAll(
      RegExp(r'\((?![EGARC6Q]\))[^)]*\d[^)]*\)', caseSensitive: false),
      ' ',
    );
  }

  static bool _isSkuOnlyLine(String line) {
    final t = line.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{2,8}\d{1,4}$').hasMatch(t)) return false;
    final letters = t.replaceAll(RegExp(r'\d'), '');
    const blocked = {'BI', 'IVA', 'RIF', 'NRO', 'TEL'};
    return !blocked.contains(letters);
  }

  static bool _isSkuToken(String token) {
    if (RegExp(r'^[A-Za-zÁÉÍÓÚáéíóúñÑ]{3,}2$').hasMatch(token)) return false;
    return RegExp(r'^[A-Z]{2,8}\d{1,4}$', caseSensitive: false).hasMatch(token);
  }

  static bool _isAmountOnlyLine(String line) {
    return RegExp(
      r'^(?:Bs\.?\s*)?(?:\d{1,3}(?:\.\d{3})+,\d{2}|\d+,\d{2})$',
      caseSensitive: false,
    ).hasMatch(line.trim());
  }

  /// `.... (G) Bs 8.988,92` o `(G) Bs 14.575,68`: monto del renglón anterior.
  static bool _isTaxAmountContinuation(String line) {
    final t = line.trim();
    if (RegExp(r'[A-Za-zÁÉÍÓÚáéíóúñÑ]{4,}').hasMatch(t)) return false;
    return RegExp(r'\([EGARC6Q]\)', caseSensitive: false).hasMatch(t) &&
        RegExp(r'\d+[.,]\d{2}').hasMatch(t);
  }

  static bool _isAddressOrMetaLine(String upper) {
    return RegExp(
      r'\b(DIRECCI[OÓ]N|TEL[EÉ]FONO|TELF\b|ZONA\s+POSTAL|CASA\s+NRO|INDEPENDENCIA|DOMICILIO|SUCURSAL|VIG[IÍ]A|EDO\.?\b|REGI[OÓ]N|PROVIDENCIA|GACETA)\b',
    ).hasMatch(upper);
  }

  /// Factura en forma libre (Serie B), distinta de un ticket térmico.
  static bool _isFormalInvoice(List<String> lines) {
    final text = lines.join('\n').toUpperCase();
    return RegExp(r'SERIE\s*"?[A-Z]"?').hasMatch(text) ||
        RegExp(r'TOTAL\s+OPERACI').hasMatch(text) ||
        RegExp(r'CONTROL\s*N').hasMatch(text);
  }

  /// En una Serie B el renglón real es la descripción, con el monto de la base.
  /// La dirección, el IGTF y el pie legal no son artículos.
  static List<InvoiceLineItem> _formalProductFallback(
    List<String> lines,
    List<InvoiceLineItem> items, {
    required double taxableBase,
  }) {
    if (!_isFormalInvoice(lines)) return items;
    final useful = [
      for (final item in items)
        if (!_isAddressOrMetaLine(item.description.toUpperCase()) &&
            !_isFiscalSummaryLine(item.description.toUpperCase()))
          item,
    ];
    if (useful.isNotEmpty) return useful;
    if (taxableBase <= 0) return useful;
    final name = _formalDescription(lines);
    if (name == null) return useful;
    return [
      InvoiceLineItem(
        description: name,
        quantity: 1,
        unitPrice: taxableBase,
        amount: taxableBase,
        taxCode: taxableBase > 0 ? 'G' : '',
      ),
    ];
  }

  static String? _formalDescription(List<String> lines) {
    final buyer = _extractBuyerName(lines).toUpperCase();
    var start = 0;
    var end = lines.length;
    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      if (RegExp(r'\bDESCRIPCI[OÓ]N\b').hasMatch(upper)) start = i + 1;
      if (start > 0 &&
          RegExp(r'BASE\s+IMPONIBLE|TOTAL\s+OPERACI').hasMatch(upper)) {
        end = i;
        break;
      }
    }
    String? best;
    var bestScore = 0;
    final from = start > 0 ? start : 0;
    final to = start > 0 ? end : lines.length;
    for (var i = from; i < to; i++) {
      final line = lines[i];
      final upper = line.toUpperCase();
      if (_isAddressOrMetaLine(upper) ||
          _isFiscalSummaryLine(upper) ||
          _isNonMerchantLine(upper)) {
        continue;
      }
      if (RegExp(
        r'\b(C\.A\.|S\.A\.|RIF|SERIE|FACTURA|CONTROL|CLIENTE|CODIGO|CANT|PRECIO|ORIGINAL|COPIA)\b',
      ).hasMatch(upper)) {
        continue;
      }
      if (RegExp(r'\d{2}/\d{2}/\d{4}').hasMatch(upper)) continue;
      if (buyer.length >= 8 && upper.contains(buyer.substring(0, 8))) continue;
      final letters = upper.replaceAll(RegExp(r'[^A-ZÁÉÍÓÚÑ]'), '');
      if (letters.length < 12) continue;
      final words = upper
          .split(RegExp(r'\s+'))
          .where((w) => RegExp(r'[A-ZÁÉÍÓÚÑ]{3,}').hasMatch(w))
          .length;
      if (words < 2) continue;
      if (letters.length > bestScore) {
        bestScore = letters.length;
        best = _sanitizeDescription(line);
      }
    }
    return best;
  }

  static bool _isTableHeaderLine(String upper) {
    return RegExp(
      r'^(C[OÓ]DIGO|DESCRIPCI[OÓ]N|CANT\.?|PRECIO|LICENCIA|UNIDAD|U\.?)\b',
    ).hasMatch(upper.trim());
  }

  static bool _amountSoon(List<String> lines, int index) {
    var looked = 0;
    for (var j = index + 1; j < lines.length && looked < 3; j++) {
      final next = lines[j].trim();
      final upper = next.toUpperCase();
      if (_isTableHeaderLine(upper) || RegExp(r'^\d{1,2}$').hasMatch(next)) {
        continue;
      }
      looked++;
      if (_isFiscalSummaryLine(upper) || _isNonMerchantLine(upper)) {
        return false;
      }
      if (_isSkuOnlyLine(next)) return false;
      if (_isPreludeQtyLine(next) ||
          _isQtyDetailLine(next) ||
          _isAmountOnlyLine(next) ||
          _isTaxAmountContinuation(next) ||
          RegExp(r'\d+[.,]\d{2}').hasMatch(next)) {
        return true;
      }
    }
    return false;
  }

  static String _normalizeTaxMarker(String raw) {
    switch (raw.toUpperCase()) {
      case 'E':
        return 'E';
      case 'A':
        return 'A';
      case 'R':
        return 'R';
      case 'G':
      case 'C':
      case '6':
      case 'Q':
        return 'G';
      default:
        return '';
    }
  }

  static String _taxOnLine(String line) {
    final wrapped = RegExp(
      r'\(([EGARC6Q])\)',
      caseSensitive: false,
    ).firstMatch(line.toUpperCase());
    if (wrapped != null) return _normalizeTaxMarker(wrapped.group(1)!);
    final trailing = RegExp(
      r'\s([EGAR])\s*$',
      caseSensitive: false,
    ).firstMatch(line);
    if (trailing != null) return _normalizeTaxMarker(trailing.group(1)!);
    return '';
  }

  /// Si `6 x 12.141,70` no cuadra con el monto OCR (dígito perdido), usa cantidad × precio.
  static InvoiceLineItem _applyQtyOverride(
    InvoiceLineItem item,
    double? pendQty,
    double? pendUnit,
  ) {
    var q = item.quantity;
    var u = item.unitPrice;
    var a = item.amount;
    if (q <= 1.001 && pendQty != null && pendQty > 0) q = pendQty;
    if (u <= 0 && pendUnit != null && pendUnit > 0) u = pendUnit;
    if (q > 1.001 && u > 0) {
      final expected = SeniatFormat.round2(q * u);
      if ((expected - a).abs() <= 0.08 ||
          a < expected * 0.5 ||
          a > expected * 1.5) {
        a = expected;
      }
    }
    if (q == item.quantity && u == item.unitPrice && a == item.amount) {
      return item;
    }
    return item.copyWith(quantity: q, unitPrice: u, amount: a);
  }

  static String _stripLooseSku(String desc) {
    final parts = desc
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length < 2) return desc;
    while (parts.length > 1 && _isSkuToken(parts.first)) {
      parts.removeAt(0);
    }
    while (parts.length > 1 && _isSkuToken(parts.last)) {
      parts.removeLast();
    }
    final rest = parts.join(' ');
    if (RegExp(r'[A-Za-zÁÉÍÓÚáéíóúñÑ]{4,}').hasMatch(rest)) return rest;
    return desc;
  }

  static int _editDistance(String a, String b) {
    if (a == b) return 0;
    if ((a.length - b.length).abs() > 2) return 3;
    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      var minRow = curr[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final del = curr[j - 1] + 1;
        final ins = prev[j] + 1;
        final sub = prev[j - 1] + cost;
        var best = del < ins ? del : ins;
        if (sub < best) best = sub;
        curr[j] = best;
        if (best < minRow) minRow = best;
      }
      if (minRow > 2) return 3;
      for (var j = 0; j < prev.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }

  static String _correctToken(String token) {
    final asZ = RegExp(r'^[A-Za-zÁÉÍÓÚáéíóúñÑ]{3,}2$').hasMatch(token)
        ? '${token.substring(0, token.length - 1)}Z'
        : token;
    final upper = asZ.toUpperCase();
    if (upper.length < 6) return asZ;
    String? best;
    var bestDist = 3;
    var ties = 0;
    for (final word in _productWords) {
      if ((word.length - upper.length).abs() > 2) continue;
      final d = _editDistance(upper, word);
      if (d < bestDist) {
        bestDist = d;
        best = word;
        ties = 1;
      } else if (d == bestDist) {
        ties++;
      }
    }
    final maxDist = upper.length >= 9 ? 2 : 1;
    final sameStem =
        best != null &&
        best.length >= 4 &&
        upper.startsWith(best.substring(0, 4));
    if (best != null &&
        ties == 1 &&
        bestDist > 0 &&
        bestDist <= maxDist &&
        (bestDist == 1 || sameStem)) {
      return best;
    }
    return asZ;
  }

  /// Deja un nombre de producto: sin `Bs ?`, sin código suelto y con OCR obvio corregido.
  static String _sanitizeDescription(String raw) {
    var s = raw;
    s = s.replaceAll(RegExp(r'\([EGARC6Q]\)', caseSensitive: false), ' ');
    s = s.replaceAll(
      RegExp(r'\([^)]*\d+[.,]\d+[^)]*\)', caseSensitive: false),
      ' ',
    );
    s = s.replaceAll(RegExp(r'\([^)A-Za-zÁÉÍÓÚáéíóúñÑ]*\)'), ' ');
    s = s.replaceAll(RegExp(r'[()]'), ' ');
    s = s.replaceAll(RegExp(r'\bBs\.?\b\s*\??', caseSensitive: false), ' ');
    s = s.replaceAll(RegExp(r'\bxBs\.?\b', caseSensitive: false), ' ');
    s = s.replaceAll(_amountRegex, ' ');
    s = s.replaceAll(
      RegExp(
        r'\d+(?:[.,]\d+)?\s*(?:KG|UND|UN)?\s*[xX×]\s*',
        caseSensitive: false,
      ),
      ' ',
    );
    s = s.replaceFirst(RegExp(r'^\d{1,3}\s*/\s*'), '');
    s = s.replaceFirst(RegExp(r'^\d{4,}\s+'), '');
    s = s.replaceAll(RegExp(r'\.{2,}'), ' ');
    s = s.replaceAll(RegExp(r'\?+'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'^[.,;:\-]+|[.,;:\-]+$'), '').trim();
    if (s.isEmpty) return '';
    s = _stripLooseSku(s);
    return s
        .split(RegExp(r'\s+'))
        .where(
          (p) => p.isNotEmpty && RegExp(r'[A-Za-zÁÉÍÓÚáéíóúñÑ0-9]').hasMatch(p),
        )
        .map(_correctToken)
        .join(' ')
        .trim();
  }

  static bool _isWeightFragment(String d) {
    final u = d.toUpperCase();
    if (!RegExp(r'\bKG\b').hasMatch(u)) return false;
    return !RegExp(
      r'\b(JAMON|CARNE|HARINA|CAFE|CAFÉ|BOLSA|POLLO|QUESO|PAPEL|ARROZ|PAN|MUSLO)\b',
    ).hasMatch(u);
  }

  static bool _descriptionUsable(String d) {
    final t = d.trim();
    if (t.length < 3 || t.contains('?')) return false;
    if (RegExp(r'\bBs\b', caseSensitive: false).hasMatch(t)) return false;
    if (_isWeightFragment(t)) return false;
    final letters = t
        .replaceAll(RegExp(r'[^A-Za-zÁÉÍÓÚáéíóúñÑ]'), '')
        .toUpperCase();
    if (letters == 'X' || letters == 'BS' || letters == 'XBS') return false;
    final upper = t.toUpperCase();
    if (_isJunkProductDescription(upper) || _isNonMerchantLine(upper)) {
      return false;
    }
    return RegExp(r'[A-Za-zÁÉÍÓÚáéíóúñÑ]{3,}').hasMatch(t);
  }

  static bool _isValidProductItem(InvoiceLineItem item) {
    if (item.amount <= 0) return false;
    if (item.amount < 10 && item.taxCode.isEmpty) return false;
    return _descriptionUsable(item.description);
  }

  static InvoiceLineItem? _tryParseItemLine(
    String line, {
    String? fallbackDescription,
  }) {
    final upper = line.toUpperCase();
    if (_totalsKeyword.hasMatch(upper) &&
        !RegExp(r'\([EGARC6Q]\)', caseSensitive: false).hasMatch(upper) &&
        fallbackDescription == null) {
      if (!RegExp(r'.{3,}').hasMatch(line.replaceAll(RegExp(r'\d'), ''))) {
        return null;
      }
    }

    var taxCode = _taxOnLine(line);
    // Farmatodo / retail: líneas con SKU numérico largo suelen ser gravadas (G)
    if (taxCode.isEmpty && RegExp(r'^\d{6,}\s+\S+').hasMatch(line)) {
      taxCode = 'G';
    }
    // Tickets tipo "01/MOUSE PAD... Bs 18.384,67" → gravado
    if (taxCode.isEmpty && RegExp(r'^\d{1,3}\s*/\s*\S+').hasMatch(line)) {
      taxCode = 'G';
    }

    final pricedLine = _withoutInlinePriceNotes(line);
    final lineForAmounts = pricedLine.replaceAll(
      RegExp(r'\bBs\.?\s*', caseSensitive: false),
      ' ',
    );
    final amounts = _stripTaxRate16Tokens(lineForAmounts);
    if (amounts.isEmpty) return null;
    final amount = amounts.last;

    double quantity = 1.0;
    double unitPrice = 0.0;
    final qtyPrice = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(?:KG|UND|UN|X)?\s*[xX×]\s*(?:Bs\.?\s*)?(\d{1,3}(?:\.\d{3})*,\d{2}|\d+[.,]\d{2})',
      caseSensitive: false,
    ).firstMatch(pricedLine);
    if (qtyPrice != null) {
      quantity = SeniatFormat.parseAmount(qtyPrice.group(1)!);
      if (quantity <= 0) quantity = 1.0;
      unitPrice = SeniatFormat.parseAmount(qtyPrice.group(2)!);
    } else if (amounts.length >= 2) {
      unitPrice = amounts[amounts.length - 2];
    }

    var description = _sanitizeDescription(line);
    if (!_descriptionUsable(description) && fallbackDescription != null) {
      description = _sanitizeDescription(fallbackDescription);
    }
    if (!_descriptionUsable(description)) return null;

    return InvoiceLineItem(
      description: description,
      quantity: quantity,
      unitPrice: unitPrice,
      amount: amount,
      taxCode: taxCode,
    );
  }

  static List<double> _allAmountsInLine(String line) {
    return _amountRegex
        .allMatches(line)
        .map((m) => SeniatFormat.parseAmount(m.group(0)!))
        .where((v) => v > 0)
        .toList();
  }

  /// Alícuotas 8/16/31% y OCR cercano ("16,90%", "16,99%").
  static bool _looksLikeTaxRateAmount(double v) {
    for (final rate in [8.0, 16.0, 31.0]) {
      if ((v - rate).abs() <= 1.5) return true;
    }
    return false;
  }

  static bool _biIvaPairPlausible(double bi, double iva) {
    if (bi < 50) return false;
    final expect = SeniatFormat.round2(bi * 0.16);
    return (expect - iva).abs() <= _taxPairTolerance(bi);
  }

  static List<double> _stripTaxRate16Tokens(String line) {
    // Quitar cualquier token de porcentaje: (16.00%), 16,90%, 16%, etc.
    final cleaned = line.replaceAll(
      RegExp(r'\(?\s*\d{1,2}(?:[.,]\d{1,2})?\s*%\s*\)?', caseSensitive: false),
      ' ',
    );
    final amounts = _allAmountsInLine(cleaned);
    if (line.contains('%')) {
      return amounts.where((v) => !_looksLikeTaxRateAmount(v)).toList();
    }
    return amounts;
  }

  static double? _lastAmountInLineOrNext(List<String> lines, int index) {
    final here = _stripTaxRate16Tokens(lines[index]);
    if (here.isNotEmpty) return here.last;
    if (index + 1 < lines.length) {
      final nextUpper = lines[index + 1].toUpperCase();
      if (!RegExp(
        r'\b(BI|IVA|TOTAL|EXENTO|EFECTIVO|TARJETA)\b',
      ).hasMatch(nextUpper)) {
        final next = _stripTaxRate16Tokens(lines[index + 1]);
        if (next.isNotEmpty) return next.last;
      }
    }
    return null;
  }

  static DateTime? _dateParts(String day, String month, String year) {
    final d = int.parse(day);
    final m = int.parse(month);
    final y = int.parse(year);
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    return DateTime(y, m, d);
  }

  /// El pie del talonario trae "desde / hasta" y la fecha en que imprimieron el formato.
  static bool _inRangeLegend(String text, int start, int end) {
    final from = start < 70 ? 0 : start - 70;
    final to = end + 40 > text.length ? text.length : end + 40;
    final window = text.substring(from, to).toUpperCase();
    return RegExp(r'\b(DESDE|HASTA|PROVIDENCIA|ELABORACI)\b').hasMatch(window);
  }

  static DateTime? _extractDate(String text) {
    final labeled = RegExp(
      r'FECHA(?:\s+DE\s+EMISI[OÓ]N|\s+DE\s+LA\s+ELABORACI[OÓ]N)?\s*[:.]?\s*(\d{1,2})\s*[-/.]\s*(\d{1,2})\s*[-/.]\s*(20\d{2})',
      caseSensitive: false,
    );
    DateTime? emision;
    DateTime? plain;
    for (final match in labeled.allMatches(text)) {
      final dt = _dateParts(match.group(1)!, match.group(2)!, match.group(3)!);
      if (dt == null) continue;
      final kind = match.group(0)!.toUpperCase();
      if (kind.contains('ELABOR') ||
          _inRangeLegend(text, match.start, match.end)) {
        continue;
      }
      if (kind.contains('EMIS')) {
        emision ??= dt;
      } else {
        plain ??= dt;
      }
    }
    if (plain != null) return plain;
    if (emision != null) return emision;

    final generic = RegExp(r'\b(\d{2})[-/](\d{2})[-/](20\d{2})\b');
    for (final match in generic.allMatches(text)) {
      if (_inRangeLegend(text, match.start, match.end)) continue;
      final dt = _dateParts(match.group(1)!, match.group(2)!, match.group(3)!);
      if (dt != null) return dt;
    }
    return null;
  }

  static final RegExp _rifPattern = RegExp(
    r'\b([JGVEP])\s*[-.]?\s*(\d{7,9})(?:\s*[-]\s*(\d))?\b',
    caseSensitive: false,
  );

  static String _formatRif(RegExpMatch match) {
    final letter = match.group(1)!.toUpperCase();
    final body = match.group(2)!;
    final check = match.group(3);
    if (letter == 'J' || letter == 'G') {
      return check != null ? '$letter-$body-$check' : '$letter-$body';
    }
    return check != null ? '$letter-$body-$check' : '$letter$body';
  }

  static (String, String) _extractRifs(
    List<String> lines, {
    String merchantName = '',
  }) {
    String merchantRif = '';
    String buyerRif = '';

    for (final line in lines) {
      final upper = line.toUpperCase();
      final match = _rifPattern.firstMatch(line);
      if (match == null) continue;

      final letter = match.group(1)!.toUpperCase();
      final formatted = _formatRif(match);
      if (_isPrinterLine(upper) ||
          upper.contains('DESDE') ||
          upper.contains('HASTA')) {
        continue;
      }
      final isClientLine =
          upper.contains('RIF/C') ||
          upper.contains('C.I') ||
          upper.contains('CI:') ||
          upper.contains('CLIENTE') ||
          upper.contains('COMPRADOR') ||
          upper.contains('PASAPORTE') ||
          upper.contains('COD. AFIL');

      if (isClientLine) {
        buyerRif = buyerRif.isEmpty ? formatted : buyerRif;
      } else if (merchantRif.isEmpty) {
        merchantRif = formatted;
      } else if (buyerRif.isEmpty &&
          (letter == 'V' || letter == 'E' || letter == 'P')) {
        buyerRif = formatted;
      }
    }

    final near = _rifNearMerchant(lines, merchantName);
    if (near != null) {
      if (buyerRif == near) buyerRif = '';
      merchantRif = near;
      if (buyerRif.isEmpty) {
        for (final line in lines) {
          final upper = line.toUpperCase();
          final match = _rifPattern.firstMatch(line);
          if (match == null) continue;
          final formatted = _formatRif(match);
          if (formatted == near) continue;
          final letter = match.group(1)!.toUpperCase();
          final isClient =
              upper.contains('RIF/C') ||
              upper.contains('C.I') ||
              upper.contains('CI:') ||
              upper.contains('CLIENTE');
          if (isClient && (letter == 'V' || letter == 'E' || letter == 'P')) {
            buyerRif = formatted;
            break;
          }
        }
      }
    }
    return (merchantRif, buyerRif);
  }

  /// RIF impreso junto a la razón social. En una foto con dos papeles,
  /// el J del ticket de atrás no sustituye al de la factura.
  static String? _rifNearMerchant(List<String> lines, String merchantName) {
    final name = merchantName.trim().toUpperCase();
    if (name.length < 4) return null;
    final needle = name.length > 12 ? name.substring(0, 12) : name;
    final idx = lines.indexWhere((l) => l.toUpperCase().contains(needle));
    if (idx < 0) return null;
    String? seller;
    String? juridico;
    String? natural;
    for (var j = idx - 2; j <= idx + 4 && j < lines.length; j++) {
      if (j < 0) continue;
      final upper = lines[j].toUpperCase();
      if (_isPrinterLine(upper) ||
          upper.contains('DESDE') ||
          upper.contains('HASTA')) {
        continue;
      }
      final buyerSlot =
          upper.contains('CLIENTE') ||
          upper.contains('COMPRADOR') ||
          upper.contains('C.I') ||
          upper.contains('RIF/C') ||
          upper.contains('PASAPORTE');
      final match = _rifPattern.firstMatch(lines[j]);
      if (match == null) continue;
      final letter = match.group(1)!.toUpperCase();
      final formatted = _formatRif(match);
      final rifLabel = RegExp(r'\bRIF\s*[:.]').hasMatch(upper);
      if (rifLabel && !buyerSlot && seller == null) {
        seller = formatted;
      } else if (buyerSlot) {
        continue;
      } else if ((letter == 'J' || letter == 'G') && juridico == null) {
        juridico = formatted;
      } else if ((letter == 'V' || letter == 'E') && natural == null) {
        natural = formatted;
      }
    }
    return seller ?? juridico ?? natural;
  }

  static bool _isPrinterLine(String upper) {
    return RegExp(r'\b(IMPRESOR|IMPRENTA|IMPRESO|GR[AÁ]FIC)\b').hasMatch(upper);
  }

  static bool _isEmailOrWebLine(String upper) {
    return upper.contains('@') ||
        upper.contains('GMAIL') ||
        upper.contains('HOTMAIL') ||
        upper.contains('.COM') ||
        upper.contains('WWW.');
  }

  /// En una forma libre el vendedor es la persona o firma encima de `Rif: V-…`,
  /// no la imprenta que aparece al pie.
  static String _merchantAboveRif(List<String> lines) {
    for (var i = 0; i < lines.length && i < 14; i++) {
      final upper = lines[i].toUpperCase();
      if (!RegExp(r'\bRIF\s*[:.]?\s*V\b').hasMatch(upper)) continue;
      if (upper.contains('COMPRADOR') ||
          upper.contains('RIF/C') ||
          upper.contains('PASAPORTE') ||
          _isPrinterLine(upper)) {
        continue;
      }
      final parts = <String>[];
      for (var j = i - 1; j >= 0 && i - j <= 3; j--) {
        final piece = lines[j].trim();
        final pu = piece.toUpperCase();
        if (piece.length < 3) continue;
        if (_isAddressMerchantLine(pu) || _isPrinterLine(pu)) break;
        if (RegExp(r'^(FACTURA|SENIAT)$').hasMatch(pu)) continue;
        parts.insert(0, piece);
        if (parts.length == 2) break;
      }
      if (parts.isNotEmpty) return parts.join(' ');
    }
    return '';
  }

  static bool _isNonMerchantLine(String upper) {
    if (upper == 'SENIAT' || upper == 'CHECKOUT' || upper == 'SELF') {
      return true;
    }
    if (RegExp(r'^(RIF\b|[JGVEP]\s*[-.]?\s*\d{7,9})').hasMatch(upper)) {
      return true;
    }
    if (RegExp(
      r'^(RAZON\s+SOCIAL|R\.S\.|CLIENTE|FACTURA|FECHA|HORA|CAJA|TIENDA|TICKET|ID\s+DE\s+ORDEN|AV\.?\s|MERIDA|CARACAS|URB\.|NIVEL|LOC\.|PB\.|MUN\.)',
    ).hasMatch(upper)) {
      return true;
    }
    if (upper.contains('RIF/C') || upper.contains('COD. AFIL')) return true;
    if (RegExp(
          r'\b(LOCAL|SECTOR|DOCUMENTO|CAJERO|CALLE|CASA)\b',
        ).hasMatch(upper) &&
        !RegExp(r'SURAKI|FARMATODO|\bC\.A\.\b|\bS\.A\.\b').hasMatch(upper)) {
      return true;
    }
    return false;
  }

  static bool _isAddressMerchantLine(String upper) {
    return RegExp(
      r'\b(DOMICILIO|SUCURSAL|DIRECCI[OÓ]N|TEL[EÉ]F|VIG[IÍ]A|EDO\.?\b)\b',
    ).hasMatch(upper);
  }

  static bool _looksLikeCompanyLine(String upper) {
    return upper.contains('FARMATODO') ||
        upper.contains('SURAKI') ||
        upper.contains('MOTOS') ||
        RegExp(r',\s*C\.?\s*A\.?\b').hasMatch(upper) ||
        RegExp(r'\bC\.A\.\b').hasMatch(upper) ||
        RegExp(r'\bS\.A\.\b').hasMatch(upper);
  }

  static String _extractMerchantName(List<String> lines) {
    final candidates = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      if (_isNonMerchantLine(upper) || _isAddressMerchantLine(upper)) continue;
      if (_isPrinterLine(upper) || _isEmailOrWebLine(upper)) continue;
      if (_looksLikeCompanyLine(upper)) candidates.add(i);
    }

    if (candidates.isNotEmpty) {
      if (_isFormalInvoice(lines) && candidates.length > 1) {
        final anchor = lines.indexWhere((l) {
          final u = l.toUpperCase();
          if (u.contains('DESDE') || u.contains('HASTA')) return false;
          return RegExp(
            r'SERIE\s*"?[A-Z]"?|TOTAL\s+OPERACI|CONTROL\s*N',
            caseSensitive: false,
          ).hasMatch(l);
        });
        candidates.sort((a, b) {
          final da = anchor < 0 ? a : (a - anchor).abs();
          final db = anchor < 0 ? b : (b - anchor).abs();
          final byDistance = da.compareTo(db);
          if (byDistance != 0) return byDistance;
          return a.compareTo(b);
        });
      }
      return lines[candidates.first].trim();
    }

    final aboveRif = _merchantAboveRif(lines);
    if (aboveRif.isNotEmpty) return aboveRif;

    for (var i = 0; i < lines.length && i < 14; i++) {
      final l = lines[i];
      final u = l.toUpperCase();
      if (_isNonMerchantLine(u) || _isAddressMerchantLine(u)) continue;
      if (_isPrinterLine(u) || _isEmailOrWebLine(u)) continue;
      if (l.length < 3) continue;
      if (RegExp(r'^\d{6,}').hasMatch(l)) continue;
      return l.trim();
    }
    return '';
  }

  static bool _isBuyerLabel(String name) {
    final upper = name
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-ZÁÉÍÓÚÑ ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (upper.length < 5) return true;
    return RegExp(
      r'^(DOCUMENTO|DOCUMEN|FACTURA|NOMBRE|DIRECCI[OÓ]N|RIF|FECHA|CLIENTE|C[OÓ]DIGO|DESCRIPCI[OÓ]N)\b',
    ).hasMatch(upper);
  }

  static String _extractBuyerName(List<String> lines) {
    final pattern = RegExp(
      r'(?:RAZ[OÓ]N\s+SOCIAL(?:\s+DEL\s+COMPRADOR)?|COMPRADOR|R\.S\.|CLIENTE)\s*[:.]?\s*(.+)',
      caseSensitive: false,
    );
    for (final line in lines) {
      final m = pattern.firstMatch(line);
      if (m == null) continue;
      final name = m.group(1)!.trim();
      if (_isBuyerLabel(name)) continue;
      return name;
    }
    return '';
  }

  /// Nº factura típico SENIAT (00001705). Rechaza teléfonos/fechas pegadas.
  static bool _looksLikeInvoiceNumber(String n) {
    if (n.length < 6 || n.length > 10) return false;
    if (n.startsWith('04')) return false; // celular
    // Fechas ddmmyyyy / mmddyyyy pegadas
    if (n.length == 8) {
      final a = int.tryParse(n.substring(0, 2)) ?? -1;
      final b = int.tryParse(n.substring(2, 4)) ?? -1;
      final y = int.tryParse(n.substring(4)) ?? -1;
      if (y >= 2020 && y <= 2035 && a >= 1 && a <= 31 && b >= 1 && b <= 12) {
        return false;
      }
    }
    return true;
  }

  /// Recupera dígitos si el OCR deformó el nº (O→0, I→1, S→5, etc.).
  /// Solo si ya hay varios dígitos reales (evita inventar "anag17as" → basura).
  static String? _digitsFromOcrToken(String raw) {
    final digitCount = RegExp(r'\d').allMatches(raw).length;
    if (digitCount < 3) return null;
    const ocrDigit = {
      'O': '0',
      'D': '0',
      'Q': '0',
      'I': '1',
      'L': '1',
      '|': '1',
      'Z': '2',
      'S': '5',
      'B': '8',
    };
    final mapped = StringBuffer();
    for (final c in raw.toUpperCase().split('')) {
      if (RegExp(r'\d').hasMatch(c)) {
        mapped.write(c);
      } else if (ocrDigit.containsKey(c)) {
        mapped.write(ocrDigit[c]);
      }
    }
    final digits = mapped.toString();
    if (_looksLikeInvoiceNumber(digits)) return digits;
    return null;
  }

  /// En factura Serie B el número es el de `Nº 003004`, no el de otro ticket en la foto.
  static String? _extractSerieInvoiceNumber(
    List<String> lines,
    String fullText,
  ) {
    for (var i = 0; i < lines.length; i++) {
      final serieUpper = lines[i].toUpperCase();
      if (!RegExp(r'\bSERIE\b', caseSensitive: false).hasMatch(lines[i])) {
        continue;
      }
      if (serieUpper.contains('DESDE') || serieUpper.contains('HASTA')) {
        continue;
      }
      for (var j = i; j <= i + 4 && j < lines.length; j++) {
        final numberUpper = lines[j].toUpperCase();
        final around = [
          if (j > 0) lines[j - 1],
          lines[j],
          if (j + 1 < lines.length) lines[j + 1],
        ].join(' ').toUpperCase();
        if (numberUpper.contains('DESDE') ||
            numberUpper.contains('HASTA') ||
            around.contains('DESDE') ||
            around.contains('HASTA')) {
          continue;
        }
        final labeled = RegExp(
          r'(?:N[º°o.]|NRO\.?|NUMERO|\bN)\s*(\d{4,10})',
          caseSensitive: false,
        ).firstMatch(lines[j]);
        if (labeled != null) {
          final n = labeled.group(1)!;
          if (n.length >= 4 && !n.startsWith('04')) return n;
        }
        if (j > i) {
          final only = RegExp(r'^(\d{4,8})$').firstMatch(lines[j].trim());
          if (only != null && !only.group(1)!.startsWith('04')) {
            return only.group(1);
          }
        }
      }
    }
    for (final inline in RegExp(
      r'SERIE\s*"?[A-Z]"?\s*N[º°o.]{0,2}\s*(\d{4,10})',
      caseSensitive: false,
    ).allMatches(fullText)) {
      if (_inRangeLegend(fullText, inline.start, inline.end)) continue;
      final n = inline.group(1)!;
      if (n.length >= 4 && !n.startsWith('04')) return n;
    }
    return null;
  }

  /// `FACTURA N° 000005` de una forma libre. Ignora el rango "desde / hasta".
  static String? _extractFormInvoiceNumber(List<String> lines) {
    for (final line in lines) {
      final upper = line.toUpperCase();
      if (upper.contains('DESDE') ||
          upper.contains('HASTA') ||
          upper.contains('NÚMERO DE FACTURA') ||
          upper.contains('NUMERO DE FACTURA')) {
        continue;
      }
      final match = RegExp(
        r'FACTURA\s*N[º°o.]?\s*[:.]?\s*(\d{4,10})',
        caseSensitive: false,
      ).firstMatch(line);
      if (match == null) continue;
      final n = match.group(1)!;
      if (!n.startsWith('04')) return n;
    }
    return null;
  }

  static String _extractInvoiceNumber(List<String> lines, String fullText) {
    final serie = _extractSerieInvoiceNumber(lines, fullText);
    if (serie != null && serie.isNotEmpty) return serie;
    final form = _extractFormInvoiceNumber(lines);
    if (form != null && form.isNotEmpty) return form;

    String? pick(String? n) {
      if (n == null) return null;
      return _looksLikeInvoiceNumber(n) ? n : null;
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final upper = line.toUpperCase();
      if (upper.contains('DESDE') || upper.contains('HASTA')) continue;

      final mSame = RegExp(
        r'FACTURA(?:\s+SERIE\s+"?[A-Z]"?)?\s*(?:N[º°o.]?|[:#])?\s*(\d{4,10})',
        caseSensitive: false,
      ).firstMatch(line);
      final same = pick(mSame?.group(1));
      if (same != null) return same;

      if (!upper.contains('FACTURA')) continue;

      // Misma línea: token OCR deformado tras FACTURA:
      final afterLabel = RegExp(
        r'FACTURA(?:\s+SERIE\s+"?[A-Z]"?)?\s*(?:N[º°o.]?|[:#])?\s*([A-Z0-9]{6,12})',
        caseSensitive: false,
      ).firstMatch(line);
      if (afterLabel != null) {
        final recovered = _digitsFromOcrToken(afterLabel.group(1)!);
        if (recovered != null) return recovered;
        final pure = pick(
          RegExp(r'\d{6,10}').firstMatch(afterLabel.group(1)!)?.group(0),
        );
        if (pure != null) return pure;
      }

      // Layout en 2 columnas: "FACTURA:" a la izquierda y "00001705" a la derecha
      // (ML Kit a veces lo pone en la misma línea o 1–5 líneas después).
      for (var j = i; j <= i + 5 && j < lines.length; j++) {
        final candidateUpper = lines[j].toUpperCase();
        if (candidateUpper.contains('DESDE') ||
            candidateUpper.contains('HASTA')) {
          continue;
        }
        final candidateLine = lines[j];
        for (final m in RegExp(r'\b(\d{6,10})\b').allMatches(candidateLine)) {
          final n = pick(m.group(1));
          if (n != null) return n;
        }
        // Línea que es solo el número (o casi)
        final only = RegExp(
          r'^\s*([A-Z0-9]{6,12})\s*$',
          caseSensitive: false,
        ).firstMatch(candidateLine);
        if (only != null && j != i) {
          final recovered = _digitsFromOcrToken(only.group(1)!);
          if (recovered != null) return recovered;
        }
      }
    }

    // Texto completo: FACTURA … número con saltos/espacios entre medias
    final loose = RegExp(
      r'FACTURA(?:\s+SERIE\s+"?[A-Z]"?)?\s*(?:N[º°o.]?|[:#])?\s*[\s\r\n]{0,80}?(\d{6,10})\b',
      caseSensitive: false,
    ).firstMatch(fullText);
    final looseN = pick(loose?.group(1));
    if (looseN != null) return looseN;

    for (final serieN in RegExp(
      r'N[º°o]\s*(\d{4,10})',
      caseSensitive: false,
    ).allMatches(fullText)) {
      if (_inRangeLegend(fullText, serieN.start, serieN.end)) continue;
      final serieLoose = pick(serieN.group(1));
      if (serieLoose != null) return serieLoose;
    }

    // Último recurso: en encabezado, número con ceros a la izquierda (00001705)
    for (var i = 0; i < lines.length && i < 18; i++) {
      final head = lines[i].toUpperCase();
      if (head.contains('DESDE') || head.contains('HASTA')) continue;
      final m = RegExp(r'\b(0\d{5,9})\b').firstMatch(lines[i]);
      final n = pick(m?.group(1));
      if (n != null) return n;
    }
    return '';
  }

  static String _extractControlOrMachine(String fullText) {
    final machine = RegExp(
      r'\b(Z[0-9A-Z]{2}\d{7})\b',
      caseSensitive: false,
    ).firstMatch(fullText);
    if (machine != null) return machine.group(1)!.toUpperCase();

    final control = RegExp(
      r'(?:N[º°o.]?\s*)?CONTROL\s*(?:N[º°o.]?\s*)?[:.]?\s*(\d{2}-\d{5,8})',
      caseSensitive: false,
    );
    for (final match in control.allMatches(fullText)) {
      final from = match.start < 40 ? 0 : match.start - 40;
      final to = match.end + 40 > fullText.length
          ? fullText.length
          : match.end + 40;
      final window = fullText.substring(from, to).toUpperCase();
      if (window.contains('DESDE') || window.contains('HASTA')) continue;
      return match.group(1)!;
    }

    if (RegExp(r'CONTROL', caseSensitive: false).hasMatch(fullText)) {
      for (final loose in RegExp(r'\b(\d{2}-\d{6})\b').allMatches(fullText)) {
        if (_inRangeLegend(fullText, loose.start, loose.end)) continue;
        return loose.group(1)!;
      }
    }
    return '';
  }
}

class SeniatOcrService {
  /// Procesa una imagen de factura con varios motores en cascada.
  static Future<ParsedReceiptDraft> analyzeReceiptImage({
    required String imagePath,
    String geminiApiKey = '',
  }) async {
    final errors = <String>[];

    // 1) Gemini Vision (si hay API key)
    if (geminiApiKey.trim().isNotEmpty) {
      try {
        final aiDraft = await _analyzeWithGeminiVision(
          imagePath: imagePath,
          apiKey: geminiApiKey.trim(),
        );
        if (aiDraft != null && aiDraft.hasUsefulFiscalData) {
          return aiDraft;
        }
        if (aiDraft != null && aiDraft.rawText.trim().isNotEmpty) {
          // Gemini devolvió texto/JSON pero sin montos útiles → reparsear
          final reparsed = SeniatReceiptParser.parseText(
            aiDraft.rawText,
            method: 'IA Gemini + Parser SENIAT',
          );
          if (reparsed.hasUsefulFiscalData) return reparsed;
        }
        errors.add('Gemini no extrajo montos útiles');
      } catch (e) {
        errors.add('Gemini: $e');
      }
    }

    // 2) ML Kit (Android / iOS)
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final text = await _recognizeWithMlKit(imagePath);
        if (text.trim().isNotEmpty) {
          final draft = SeniatReceiptParser.parseText(
            text,
            method: 'OCR Offline (ML Kit)',
          );
          if (draft.hasUsefulFiscalData || draft.rawText.trim().isNotEmpty) {
            return draft;
          }
        } else {
          errors.add('ML Kit no leyó texto en la imagen');
        }
      } catch (e) {
        errors.add('ML Kit: $e');
      }
    }

    // 3) Tesseract (Linux / escritorio)
    if (!kIsWeb &&
        (Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
      try {
        final text = await _recognizeWithTesseract(imagePath);
        if (text != null && text.trim().isNotEmpty) {
          return SeniatReceiptParser.parseText(
            text,
            method: 'OCR Local (Tesseract)',
          );
        }
        errors.add(
          'Tesseract no disponible o no leyó texto. '
          'En Ubuntu: sudo apt install tesseract-ocr tesseract-ocr-spa',
        );
      } catch (e) {
        errors.add('Tesseract: $e');
      }
    }

    final hint = errors.isEmpty
        ? 'No hay motor OCR disponible en este dispositivo.'
        : errors.join(' | ');

    return ParsedReceiptDraft(
      date: DateTime.now(),
      invoiceNumber: '',
      controlOrMachine: '',
      merchantName: '',
      merchantRif: '',
      buyerName: '',
      buyerIdOrRif: '',
      exemptAmount: 0.0,
      taxableBase16: 0.0,
      vatAmount16: 0.0,
      totalAmount: 0.0,
      rawText: hint,
      extractionMethod: 'Lectura fallida — completa manual o pega el texto',
    );
  }

  static Future<String> _recognizeWithMlKit(String imagePath) async {
    final inputImage = InputImage.fromFilePath(imagePath);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final recognized = await recognizer.processImage(inputImage);
      // Fusionar por posición Y: "FACTURA:" (izq) + "00001705" (der) → una línea
      final pieces = <({double y, double x, double h, String text})>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final box = line.boundingBox;
          if (box == null) {
            pieces.add((
              y: pieces.length.toDouble() * 40,
              x: 0,
              h: 20,
              text: line.text,
            ));
            continue;
          }
          pieces.add((
            y: box.top.toDouble(),
            x: box.left.toDouble(),
            h: box.height.toDouble().clamp(8, 80),
            text: line.text,
          ));
        }
      }
      if (pieces.isEmpty) return recognized.text;

      pieces.sort((a, b) {
        final dy = a.y.compareTo(b.y);
        return dy != 0 ? dy : a.x.compareTo(b.x);
      });

      final merged = <String>[];
      var i = 0;
      while (i < pieces.length) {
        final base = pieces[i];
        final yTol = (base.h * 0.7).clamp(10.0, 28.0);
        final group = <({double y, double x, double h, String text})>[base];
        var j = i + 1;
        while (j < pieces.length && (pieces[j].y - base.y).abs() <= yTol) {
          group.add(pieces[j]);
          j++;
        }
        group.sort((a, b) => a.x.compareTo(b.x));
        merged.add(
          group.map((e) => e.text.trim()).where((t) => t.isNotEmpty).join(' '),
        );
        i = j;
      }
      final rebuilt = merged.join('\n').trim();
      return rebuilt.isNotEmpty ? rebuilt : recognized.text;
    } finally {
      await recognizer.close();
    }
  }

  static Future<String?> _recognizeWithTesseract(String imagePath) async {
    final langAttempts = ['spa+eng', 'spa', 'eng'];
    for (final lang in langAttempts) {
      try {
        final res = await Process.run('tesseract', [
          imagePath,
          'stdout',
          '-l',
          lang,
          '--psm',
          '6',
        ]);
        if (res.exitCode == 0) {
          final text = (res.stdout as String).trim();
          if (text.isNotEmpty) return text;
        }
      } catch (_) {
        return null; // binario no instalado
      }
    }
    return null;
  }

  static double _asDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    if (value is String) return SeniatFormat.parseAmount(value);
    return 0.0;
  }

  static Future<ParsedReceiptDraft?> _analyzeWithGeminiVision({
    required String imagePath,
    required String apiKey,
  }) async {
    final bytes = await File(imagePath).readAsBytes();
    // Comprimir si la foto es enorme (evita timeouts / 413)
    final payloadBytes = bytes.length > 4 * 1024 * 1024
        ? bytes.sublist(0, bytes.length) // se envía igual; el picker ya limita
        : bytes;
    final b64 = base64Encode(payloadBytes);
    final lower = imagePath.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');

    const prompt = '''
Eres un extractor de facturas fiscales venezolanas SENIAT (tickets Z1F/ZZP y Serie B).
Lee TODO el ticket aunque esté rotado, borroso o con brillo.
Responde ÚNICAMENTE con un JSON válido (sin markdown):
{
  "fecha": "YYYY-MM-DD",
  "numero_factura": "",
  "control_o_maquina": "",
  "comercio": "",
  "rif_comercio": "",
  "nombre_cliente": "",
  "rif_o_ci_cliente": "",
  "exento": 0.00,
  "base_imponible_16": 0.00,
  "iva_16": 0.00,
  "total": 0.00,
  "texto_ocr": "transcripción completa del ticket",
  "items": [
    {
      "descripcion": "producto",
      "cantidad": 1.0,
      "precio_unitario": 0.00,
      "monto": 0.00,
      "alicuota": "G"
    }
  ]
}
Montos en número decimal con punto. Alicuota: E, G, A o R.
Incluye todos los renglones visibles.
''';

    final models = <String>[
      'gemini-2.0-flash',
      'gemini-1.5-flash',
      'gemini-2.5-flash',
    ];

    Object? lastError;
    for (final model in models) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
        );

        final response = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {'text': prompt},
                      {
                        'inline_data': {'mime_type': mime, 'data': b64},
                      },
                    ],
                  },
                ],
                'generationConfig': {
                  'responseMimeType': 'application/json',
                  'temperature': 0.1,
                },
              }),
            )
            .timeout(const Duration(seconds: 40));

        if (response.statusCode != 200) {
          lastError = 'HTTP ${response.statusCode} ($model)';
          continue;
        }

        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>?;
        if (candidates == null || candidates.isEmpty) {
          lastError = 'Sin candidatos ($model)';
          continue;
        }
        final parts =
            ((candidates.first as Map<String, dynamic>)['content']
                    as Map<String, dynamic>)['parts']
                as List<dynamic>;
        var jsonText = (parts.first as Map<String, dynamic>)['text'] as String;
        jsonText = jsonText.trim();
        if (jsonText.startsWith('```')) {
          jsonText = jsonText
              .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
              .replaceFirst(RegExp(r'\s*```$'), '');
        }

        final data = jsonDecode(jsonText) as Map<String, dynamic>;
        final parsedDate =
            DateTime.tryParse((data['fecha'] as String?) ?? '') ??
            DateTime.now();

        final items = <InvoiceLineItem>[];
        final rawItems = data['items'];
        if (rawItems is List) {
          for (final e in rawItems) {
            if (e is! Map) continue;
            final map = Map<String, dynamic>.from(e);
            final desc = (map['descripcion'] as String?)?.trim() ?? '';
            final amount = _asDouble(map['monto']);
            if (desc.isEmpty || amount <= 0) continue;
            items.add(
              InvoiceLineItem(
                description: desc,
                quantity: _asDouble(map['cantidad']) == 0
                    ? 1.0
                    : _asDouble(map['cantidad']),
                unitPrice: _asDouble(map['precio_unitario']),
                amount: amount,
                taxCode: ((map['alicuota'] as String?) ?? '').toUpperCase(),
              ),
            );
          }
        }

        final ocrTranscript = (data['texto_ocr'] as String?) ?? jsonText;

        return ParsedReceiptDraft(
          date: parsedDate,
          invoiceNumber: (data['numero_factura'] as String?) ?? '',
          controlOrMachine: (data['control_o_maquina'] as String?) ?? '',
          merchantName: (data['comercio'] as String?) ?? '',
          merchantRif: (data['rif_comercio'] as String?) ?? '',
          buyerName: (data['nombre_cliente'] as String?) ?? '',
          buyerIdOrRif: (data['rif_o_ci_cliente'] as String?) ?? '',
          exemptAmount: _asDouble(data['exento']),
          taxableBase16: _asDouble(data['base_imponible_16']),
          vatAmount16: _asDouble(data['iva_16']),
          totalAmount: _asDouble(data['total']),
          rawText: ocrTranscript,
          extractionMethod: 'IA Gemini Vision ($model)',
          lineItems: items,
        );
      } catch (e) {
        lastError = e;
      }
    }

    if (lastError != null) {
      throw Exception(lastError);
    }
    return null;
  }
}
