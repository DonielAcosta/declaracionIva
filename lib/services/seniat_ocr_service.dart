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
  });
}

/// Analizador especializado en tickets de máquinas fiscales (Z1F, ZZP, etc.)
/// y facturas Serie B emitidas bajo normativa SENIAT en Venezuela.
class SeniatReceiptParser {
  static final RegExp _amountRegex =
      RegExp(r'(\d{1,3}(?:\.\d{3})+,\d{2}|\d+[.,]\d{2})');

  static ParsedReceiptDraft parseText(
    String rawText, {
    String method = 'OCR Local SENIAT',
  }) {
    final lines = rawText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final date = _extractDate(rawText) ?? DateTime.now();
    final rifs = _extractRifs(lines);
    final merchantRif = rifs.$1;
    final buyerIdOrRif = rifs.$2;
    final merchantName = _extractMerchantName(lines);
    final buyerName = _extractBuyerName(lines);
    final invoiceNumber = _extractInvoiceNumber(lines, rawText);
    final controlOrMachine = _extractControlOrMachine(rawText);

    double? exempt;
    double? bi16;
    double? iva16;
    double? total;
    double sumExemptItems = 0.0;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final upper = line.toUpperCase();

      // Suma de respaldo de líneas individuales marcadas con (E)
      if (upper.contains('(E)')) {
        final v = _lastAmountInLineOrNext(lines, i);
        if (v != null) sumExemptItems += v;
      }

      // Exento
      if (RegExp(r'\b(EXENTO|BASE\s+EXENTA)\b').hasMatch(upper)) {
        exempt = _lastAmountInLineOrNext(lines, i) ?? exempt;
      }

      // Base Imponible 16% (ej: "BI G16,00% Bs 8.617,29 IVA G16,00% Bs 1.378,77" o "BI G (16,00%)")
      if (RegExp(r'(\bBI\s*G|\bBASE\s+IMPONIBLE\b)').hasMatch(upper)) {
        final filtered = _stripTaxRate16Tokens(line);
        if (upper.contains('IVA') && filtered.length >= 2) {
          // Línea combinada tipo Farmatodo: BI G16,00% Bs 8.617,29 IVA G16,00% Bs 1.378,77
          bi16 = filtered[0];
          iva16 = filtered[1];
        } else if (filtered.isNotEmpty) {
          bi16 = filtered.last;
        } else if (i + 1 < lines.length) {
          final nextAmounts = _stripTaxRate16Tokens(lines[i + 1]);
          if (nextAmounts.isNotEmpty) bi16 = nextAmounts.last;
        }
      }

      // IVA 16% en su propia línea (ej: "IVA G (16,00%) Bs 4.069,05" o "I.V.A. 16 %: 2.561,30")
      if (iva16 == null &&
          RegExp(r'(\bIVA\s*G|\bI\.?V\.?A\.?\s*16)').hasMatch(upper) &&
          !upper.startsWith('BI')) {
        final filtered = _stripTaxRate16Tokens(line);
        if (filtered.isNotEmpty) {
          iva16 = filtered.last;
        } else if (i + 1 < lines.length) {
          final nextAmounts = _stripTaxRate16Tokens(lines[i + 1]);
          if (nextAmounts.isNotEmpty) iva16 = nextAmounts.last;
        }
      }

      // Total operación / Total factura (evitando SUBTTL o TOTAL ITEMS)
      if (RegExp(r'^(TOTAL(\s+OPERACI[OÓ]N)?)\b').hasMatch(upper) &&
          !upper.contains('SUB') &&
          !upper.contains('ITEM')) {
        final v = _lastAmountInLineOrNext(lines, i);
        if (v != null && v > 0) {
          total = v;
        }
      }
    }

    var finalExempt = SeniatFormat.round2(
      exempt ?? (sumExemptItems > 0 ? sumExemptItems : 0.0),
    );
    var finalBi16 = SeniatFormat.round2(bi16 ?? 0.0);
    var finalIva16 = SeniatFormat.round2(iva16 ?? 0.0);

    // Reconciliación matemática fiscal al 16%
    if (finalBi16 > 0 && finalIva16 == 0) {
      finalIva16 = SeniatFormat.round2(finalBi16 * 0.16);
    } else if (finalIva16 > 0 && finalBi16 == 0) {
      finalBi16 = SeniatFormat.round2(finalIva16 / 0.16);
    }

    var finalTotal = SeniatFormat.round2(
      total ?? (finalExempt + finalBi16 + finalIva16),
    );
    if (finalTotal == 0 && (finalExempt + finalBi16 + finalIva16) > 0) {
      finalTotal = SeniatFormat.round2(finalExempt + finalBi16 + finalIva16);
    }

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
      rawText: rawText,
      extractionMethod: method,
    );
  }

  static List<double> _allAmountsInLine(String line) {
    return _amountRegex
        .allMatches(line)
        .map((m) => SeniatFormat.parseAmount(m.group(0)!))
        .toList();
  }

  /// Elimina tokens de porcentaje como "G16,00%", "(16,00%)" o "16 %" antes de extraer montos en Bs.
  static List<double> _stripTaxRate16Tokens(String line) {
    final cleaned = line.replaceAll(
      RegExp(r'\(?(?:[A-Z])?\s*(?:16|8|31)(?:[.,]00)?\s*%\)?', caseSensitive: false),
      ' ',
    );
    return _allAmountsInLine(cleaned);
  }

  static double? _lastAmountInLineOrNext(List<String> lines, int index) {
    final here = _stripTaxRate16Tokens(lines[index]);
    if (here.isNotEmpty) return here.last;
    if (index + 1 < lines.length) {
      final nextUpper = lines[index + 1].toUpperCase();
      if (!RegExp(r'\b(BI|IVA|TOTAL|EXENTO|EFECTIVO|TARJETA)\b')
          .hasMatch(nextUpper)) {
        final next = _stripTaxRate16Tokens(lines[index + 1]);
        if (next.isNotEmpty) return next.last;
      }
    }
    return null;
  }

  static DateTime? _extractDate(String text) {
    // Busca FECHA: DD-MM-YYYY o DD/MM/YYYY
    final labeled = RegExp(
      r'FECHA\s*[:.]?\s*(\d{2})[-/](\d{2})[-/](20\d{2})',
      caseSensitive: false,
    ).firstMatch(text);
    if (labeled != null) {
      final d = int.parse(labeled.group(1)!);
      final m = int.parse(labeled.group(2)!);
      final y = int.parse(labeled.group(3)!);
      return DateTime(y, m, d);
    }

    final generic = RegExp(r'\b(\d{2})[-/](\d{2})[-/](20\d{2})\b').firstMatch(text);
    if (generic != null) {
      final d = int.parse(generic.group(1)!);
      final m = int.parse(generic.group(2)!);
      final y = int.parse(generic.group(3)!);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    return null;
  }

  static (String, String) _extractRifs(List<String> lines) {
    String merchantRif = '';
    String buyerRif = '';
    final rifPattern = RegExp(
      r'\b([JGVEP])\s*[-.]?\s*(\d{7,9})(?:\s*[-]\s*(\d))?\b',
      caseSensitive: false,
    );

    for (final line in lines) {
      final upper = line.toUpperCase();
      final match = rifPattern.firstMatch(line);
      if (match == null) continue;

      final letter = match.group(1)!.toUpperCase();
      final body = match.group(2)!;
      final check = match.group(3);
      final formatted =
          check != null ? '$letter-$body-$check' : '$letter$body';

      final isClientLine = upper.contains('RIF/C') ||
          upper.contains('C.I') ||
          upper.contains('CI:') ||
          upper.contains('CLIENTE') ||
          upper.contains('COD. AFIL') ||
          (merchantRif.isNotEmpty && upper.startsWith('RIF:'));

      if (isClientLine && buyerRif.isEmpty) {
        buyerRif = formatted;
      } else if (merchantRif.isEmpty) {
        merchantRif =
            check != null ? '$letter-$body-$check' : '$letter-$body';
      } else if (buyerRif.isEmpty) {
        buyerRif = formatted;
      }
    }
    return (merchantRif, buyerRif);
  }

  static String _extractMerchantName(List<String> lines) {
    for (var i = 0; i < lines.length && i < 8; i++) {
      final l = lines[i];
      final u = l.toUpperCase();
      if (u == 'SENIAT' ||
          RegExp(r'^(RIF\b|[JGVEP]\s*[-.]?\s*\d{7,9})').hasMatch(u)) {
        continue;
      }
      if (l.length >= 3) return l;
    }
    return '';
  }

  static String _extractBuyerName(List<String> lines) {
    final pattern = RegExp(
      r'(?:RAZON\s+SOCIAL|R\.S\.|CLIENTE)\s*[:.]?\s*(.+)',
      caseSensitive: false,
    );
    for (final line in lines) {
      final m = pattern.firstMatch(line);
      if (m != null) {
        return m.group(1)!.trim();
      }
    }
    return '';
  }

  static String _extractInvoiceNumber(List<String> lines, String fullText) {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final mSame = RegExp(
        r'FACTURA(?:\s+SERIE\s+"?[A-Z]"?)?\s*(?:N[º°o.]?|[:])?\s*(\d{4,10})',
        caseSensitive: false,
      ).firstMatch(line);
      if (mSame != null) return mSame.group(1)!;

      if (line.toUpperCase().startsWith('FACTURA:') && i + 1 < lines.length) {
        // A veces el número de factura sale al extremo derecho o en la línea contigua
        final mNum = RegExp(r'\b(\d{6,10})\b').firstMatch(line);
        if (mNum != null) return mNum.group(1)!;
        final mNext = RegExp(r'^(\d{6,10})\b').firstMatch(lines[i + 1]);
        if (mNext != null) return mNext.group(1)!;
      }
    }
    final serieN = RegExp(r'N[º°o]\s*(\d{4,10})', caseSensitive: false)
        .firstMatch(fullText);
    if (serieN != null) return serieN.group(1)!;
    return '';
  }

  static String _extractControlOrMachine(String fullText) {
    // Registro de Máquina Fiscal SENIAT (ej: Z1F0022378, ZZP0009170, ZZP0025377)
    final machine =
        RegExp(r'\b(Z[0-9A-Z]{2}\d{7})\b', caseSensitive: false)
            .firstMatch(fullText);
    if (machine != null) return machine.group(1)!.toUpperCase();

    // Número de Control Serie B (ej: 00-006904)
    final control = RegExp(
      r'CONTROL\s*N[º°o.]?\s*[:.]?\s*([0-9]{2}-[0-9]{5,8})',
      caseSensitive: false,
    ).firstMatch(fullText);
    if (control != null) return control.group(1)!;

    return '';
  }
}

class SeniatOcrService {
  /// Procesa una imagen de factura:
  /// 1. Si el usuario configuró API Key de Gemini, usa visión IA multimodal (lee incluso fotos rotadas).
  /// 2. En Android/iOS usa Google ML Kit Text Recognition 100% offline y gratuito.
  /// 3. En Linux intenta usar `tesseract` si está instalado; si no, abre el formulario asistido con foto.
  static Future<ParsedReceiptDraft> analyzeReceiptImage({
    required String imagePath,
    String geminiApiKey = '',
  }) async {
    if (geminiApiKey.trim().isNotEmpty) {
      try {
        final aiDraft = await _analyzeWithGeminiVision(
          imagePath: imagePath,
          apiKey: geminiApiKey.trim(),
        );
        if (aiDraft != null) return aiDraft;
      } catch (_) {
        // Si falla la conexión, cae automáticamente a OCR local offline.
      }
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final recognized = await recognizer.processImage(inputImage);
        return SeniatReceiptParser.parseText(
          recognized.text,
          method: 'OCR Offline (ML Kit)',
        );
      } finally {
        await recognizer.close();
      }
    }

    if (!kIsWeb && Platform.isLinux) {
      try {
        final res = await Process.run('tesseract', [
          imagePath,
          'stdout',
          '-l',
          'spa+eng',
        ]);
        if (res.exitCode == 0) {
          final text = (res.stdout as String).trim();
          if (text.isNotEmpty) {
            return SeniatReceiptParser.parseText(
              text,
              method: 'OCR Local (Tesseract)',
            );
          }
        }
      } catch (_) {
        // Tesseract no instalado en escritorio; continúa a carga asistida con vista previa de la foto.
      }
    }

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
      rawText: '',
      extractionMethod: 'Captura Manual con Foto',
    );
  }

  static Future<ParsedReceiptDraft?> _analyzeWithGeminiVision({
    required String imagePath,
    required String apiKey,
  }) async {
    final bytes = await File(imagePath).readAsBytes();
    final b64 = base64Encode(bytes);
    final lower = imagePath.toLowerCase();
    final mime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$apiKey',
    );

    const prompt = '''
Extrae los datos fiscales de esta factura venezolana del SENIAT y responde ÚNICAMENTE con un JSON válido (sin bloques markdown):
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
  "total": 0.00
}
''';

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
                    'inline_data': {
                      'mime_type': mime,
                      'data': b64,
                    },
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
        .timeout(const Duration(seconds: 25));

    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final parts =
        ((candidates.first as Map<String, dynamic>)['content']
            as Map<String, dynamic>)['parts'] as List<dynamic>;
    final jsonText = (parts.first as Map<String, dynamic>)['text'] as String;
    final data = jsonDecode(jsonText) as Map<String, dynamic>;

    final parsedDate =
        DateTime.tryParse((data['fecha'] as String?) ?? '') ?? DateTime.now();

    return ParsedReceiptDraft(
      date: parsedDate,
      invoiceNumber: (data['numero_factura'] as String?) ?? '',
      controlOrMachine: (data['control_o_maquina'] as String?) ?? '',
      merchantName: (data['comercio'] as String?) ?? '',
      merchantRif: (data['rif_comercio'] as String?) ?? '',
      buyerName: (data['nombre_cliente'] as String?) ?? '',
      buyerIdOrRif: (data['rif_o_ci_cliente'] as String?) ?? '',
      exemptAmount: (data['exento'] as num?)?.toDouble() ?? 0.0,
      taxableBase16: (data['base_imponible_16'] as num?)?.toDouble() ?? 0.0,
      vatAmount16: (data['iva_16'] as num?)?.toDouble() ?? 0.0,
      totalAmount: (data['total'] as num?)?.toDouble() ?? 0.0,
      rawText: jsonText,
      extractionMethod: 'IA Gemini Vision',
    );
  }
}
