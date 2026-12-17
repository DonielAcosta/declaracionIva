import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../models/tax_models.dart';
import '../services/duplicate_validator.dart';
import '../services/seniat_ocr_service.dart';
import '../services/storage_service.dart';
import '../widgets/invoice_items_panel.dart';

class InvoiceEditorSheet extends StatefulWidget {
  final TaxpayerProfile profile;
  final StorageService storageService;
  final List<InvoiceRecord> existingInvoices;
  final InvoiceRecord? existing;
  final String? initialImagePath;
  final String? initialImageSha256;
  final ParsedReceiptDraft? initialDraft;

  const InvoiceEditorSheet({
    super.key,
    required this.profile,
    required this.storageService,
    required this.existingInvoices,
    this.existing,
    this.initialImagePath,
    this.initialImageSha256,
    this.initialDraft,
  });

  @override
  State<InvoiceEditorSheet> createState() => _InvoiceEditorSheetState();
}

class _InvoiceEditorSheetState extends State<InvoiceEditorSheet> {
  final _formKey = GlobalKey<FormState>();

  late DateTime _selectedDate;
  String? _imagePath;
  String? _imageSha256;
  String _extractionMethod = '';
  bool _isAnalyzing = false;
  bool _autoCalcVat = true;

  late final TextEditingController _merchantCtrl;
  late final TextEditingController _merchantRifCtrl;
  late final TextEditingController _invoiceNumCtrl;
  late final TextEditingController _controlCtrl;
  late final TextEditingController _buyerNameCtrl;
  late final TextEditingController _buyerRifCtrl;
  late final TextEditingController _exemptCtrl;
  late final TextEditingController _base16Ctrl;
  late final TextEditingController _vat16Ctrl;
  late final TextEditingController _totalCtrl;
  late final TextEditingController _notesCtrl;

  bool _includeInDeclaration = true;
  bool _hasFiscalCreditRight = true;
  List<InvoiceLineItem> _lineItems = [];
  int? _selectedItemIndex;
  String? _rawOcrText;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final draft = widget.initialDraft;

    _selectedDate = ex?.date ?? draft?.date ?? DateTime.now();
    _imagePath = widget.initialImagePath ?? ex?.imagePath;
    _imageSha256 = widget.initialImageSha256 ?? ex?.imageSha256;
    _extractionMethod = draft?.extractionMethod ?? '';
    _rawOcrText = draft?.rawText ?? ex?.rawOcrText;
    if (draft?.lineItems.isNotEmpty == true) {
      _lineItems = List<InvoiceLineItem>.from(draft!.lineItems);
    } else if (ex != null) {
      _lineItems = List<InvoiceLineItem>.from(resolveInvoiceLineItems(ex));
    } else {
      _lineItems = const [];
    }

    _merchantCtrl = TextEditingController(
      text: ex?.merchantName ?? draft?.merchantName ?? '',
    );
    _merchantRifCtrl = TextEditingController(
      text: ex?.merchantRif ?? draft?.merchantRif ?? '',
    );
    _invoiceNumCtrl = TextEditingController(
      text: ex?.invoiceNumber ?? draft?.invoiceNumber ?? '',
    );
    _controlCtrl = TextEditingController(
      text: ex?.controlOrMachine ?? draft?.controlOrMachine ?? '',
    );
    _buyerNameCtrl = TextEditingController(
      text: ex?.buyerName ?? draft?.buyerName ?? widget.profile.fullName,
    );
    _buyerRifCtrl = TextEditingController(
      text:
          ex?.buyerIdOrRif ?? draft?.buyerIdOrRif ?? widget.profile.rifOrCedula,
    );

    final initExempt = ex?.exemptAmount ?? draft?.exemptAmount ?? 0.0;
    final initBase16 = ex?.taxableBase16 ?? draft?.taxableBase16 ?? 0.0;
    final initVat16 = ex?.vatAmount16 ?? draft?.vatAmount16 ?? 0.0;
    final initTotal = ex?.totalAmount ?? draft?.totalAmount ?? 0.0;

    _exemptCtrl = TextEditingController(
      text: initExempt > 0 ? SeniatFormat.portalInput(initExempt) : '0,00',
    );
    _base16Ctrl = TextEditingController(
      text: initBase16 > 0 ? SeniatFormat.portalInput(initBase16) : '0,00',
    );
    _vat16Ctrl = TextEditingController(
      text: initVat16 > 0 ? SeniatFormat.portalInput(initVat16) : '0,00',
    );
    _totalCtrl = TextEditingController(
      text: initTotal > 0 ? SeniatFormat.portalInput(initTotal) : '0,00',
    );
    _notesCtrl = TextEditingController(text: ex?.notes ?? '');

    _includeInDeclaration = ex?.includeInDeclaration ?? true;
    _hasFiscalCreditRight = ex?.hasFiscalCreditRight ?? true;

    if (ex == null && !_currentBuyerMatchesProfile()) {
      _includeInDeclaration = false;
    }
  }

  @override
  void dispose() {
    _merchantCtrl.dispose();
    _merchantRifCtrl.dispose();
    _invoiceNumCtrl.dispose();
    _controlCtrl.dispose();
    _buyerNameCtrl.dispose();
    _buyerRifCtrl.dispose();
    _exemptCtrl.dispose();
    _base16Ctrl.dispose();
    _vat16Ctrl.dispose();
    _totalCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  InvoiceRecord _buildCandidateRecord() {
    final exempt = SeniatFormat.parseAmount(_exemptCtrl.text);
    final base16 = SeniatFormat.parseAmount(_base16Ctrl.text);
    final vat16 = SeniatFormat.parseAmount(_vat16Ctrl.text);
    var total = SeniatFormat.parseAmount(_totalCtrl.text);
    if (total <= 0) {
      total = SeniatFormat.round2(exempt + base16 + vat16);
    }

    return InvoiceRecord(
      id: widget.existing?.id ?? 'inv-${DateTime.now().millisecondsSinceEpoch}',
      date: _selectedDate,
      invoiceNumber: _invoiceNumCtrl.text.trim(),
      controlOrMachine: _controlCtrl.text.trim(),
      merchantName: _merchantCtrl.text.trim().isEmpty
          ? 'Comercio sin nombre'
          : _merchantCtrl.text.trim(),
      merchantRif: _merchantRifCtrl.text.trim(),
      buyerName: _buyerNameCtrl.text.trim(),
      buyerIdOrRif: _buyerRifCtrl.text.trim(),
      exemptAmount: exempt,
      taxableBase16: base16,
      vatAmount16: vat16,
      totalAmount: total,
      includeInDeclaration: _includeInDeclaration,
      hasFiscalCreditRight: _hasFiscalCreditRight,
      imagePath: _imagePath,
      imageSha256: _imageSha256,
      rawOcrText: _rawOcrText,
      notes: _notesCtrl.text.trim(),
      lineItems: _lineItems,
    );
  }

  DuplicateInvoiceMatch? _currentDuplicateMatch() {
    return DuplicateInvoiceValidator.findDuplicate(
      candidate: _buildCandidateRecord(),
      existingInvoices: widget.existingInvoices,
      ignoreInvoiceId: widget.existing?.id,
    );
  }

  bool _currentBuyerMatchesProfile() {
    final temp = InvoiceRecord(
      id: 'tmp',
      date: _selectedDate,
      invoiceNumber: '',
      merchantName: '',
      buyerIdOrRif: _buyerRifCtrl.text.trim(),
      totalAmount: 0,
    );
    return temp.matchesTaxpayer(widget.profile);
  }

  bool _isMissingRifDigit() {
    final temp = InvoiceRecord(
      id: 'tmp',
      date: _selectedDate,
      invoiceNumber: '',
      merchantName: '',
      buyerIdOrRif: _buyerRifCtrl.text.trim(),
      totalAmount: 0,
    );
    return temp.isMissingRifCheckDigit;
  }

  void _recalculateTotals({bool recalcVatFromBase = true}) {
    final ex = SeniatFormat.parseAmount(_exemptCtrl.text);
    final b16 = SeniatFormat.parseAmount(_base16Ctrl.text);
    double v16 = SeniatFormat.parseAmount(_vat16Ctrl.text);

    if (recalcVatFromBase && _autoCalcVat) {
      v16 = SeniatFormat.round2(b16 * 0.16);
      _vat16Ctrl.text = SeniatFormat.portalInput(v16);
    }

    final tot = SeniatFormat.round2(ex + b16 + v16);
    _totalCtrl.text = SeniatFormat.portalInput(tot);
    setState(() {});
  }

  Future<void> _pickAndScan(ImageSource source) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      imageQuality: 100,
      maxWidth: 2600,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (picked == null) return;

    setState(() {
      _isAnalyzing = true;
    });

    try {
      final hash = await widget.storageService.computeImageSha256(picked.path);
      final savedPath = await widget.storageService.persistReceiptImage(
        picked.path,
      );
      final draft = await SeniatOcrService.analyzeReceiptImage(
        imagePath: savedPath,
        geminiApiKey: widget.profile.geminiApiKey,
      );

      if (!mounted) return;
      setState(() {
        _imagePath = savedPath;
        _imageSha256 = hash;
        _extractionMethod = draft.extractionMethod;
        _selectedDate = draft.date;
        if (draft.merchantName.isNotEmpty) {
          _merchantCtrl.text = draft.merchantName;
        }
        if (draft.merchantRif.isNotEmpty) {
          _merchantRifCtrl.text = draft.merchantRif;
        }
        if (draft.invoiceNumber.isNotEmpty) {
          _invoiceNumCtrl.text = draft.invoiceNumber;
        }
        if (draft.controlOrMachine.isNotEmpty) {
          _controlCtrl.text = draft.controlOrMachine;
        }
        if (draft.buyerName.isNotEmpty) {
          _buyerNameCtrl.text = draft.buyerName;
        }
        if (draft.buyerIdOrRif.isNotEmpty) {
          _buyerRifCtrl.text = draft.buyerIdOrRif;
        }
        _exemptCtrl.text = SeniatFormat.portalInput(draft.exemptAmount);
        _base16Ctrl.text = SeniatFormat.portalInput(draft.taxableBase16);
        _vat16Ctrl.text = SeniatFormat.portalInput(draft.vatAmount16);
        _totalCtrl.text = SeniatFormat.portalInput(draft.totalAmount);
        _lineItems = List<InvoiceLineItem>.from(draft.lineItems);
        _selectedItemIndex = null;
        _rawOcrText = draft.rawText;

        if (!_currentBuyerMatchesProfile()) {
          _includeInDeclaration = false;
        }
      });

      if (!draft.hasUsefulFiscalData && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('No se leyeron los montos'),
            content: SingleChildScrollView(
              child: Text(
                '${draft.extractionMethod}\n\n'
                'Consejos:\n'
                '• Foto nítida, de frente, sin flash fuerte\n'
                '• Que se vea BI / IVA / TOTAL completos\n'
                '• En teléfono Android el OCR local (ML Kit) funciona offline\n'
                '• En PC instala Tesseract o configura Gemini en Contribuyente\n'
                '• También puedes usar “Pegar texto”\n\n'
                'Detalle:\n${draft.rawText}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _pasteOcrTextDialog();
                },
                child: const Text('Pegar texto'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Completar a mano'),
              ),
            ],
          ),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Leído: ${draft.extractionMethod} · '
              'Total ${SeniatFormat.bs(draft.totalAmount)} Bs.',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo analizar la foto: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
        });
      }
    }
  }

  Future<void> _pasteOcrTextDialog() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pegar texto de factura'),
        content: TextField(
          controller: ctrl,
          maxLines: 10,
          decoration: const InputDecoration(
            hintText:
                'Pega aquí el texto del ticket SENIAT para extraer montos, RIF, fecha y factura automáticamente...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Extraer Datos'),
          ),
        ],
      ),
    );

    if (text == null || text.trim().isEmpty) return;
    final draft = SeniatReceiptParser.parseText(
      text,
      method: 'Texto Pegado SENIAT',
    );
    setState(() {
      _extractionMethod = draft.extractionMethod;
      _selectedDate = draft.date;
      if (draft.merchantName.isNotEmpty) {
        _merchantCtrl.text = draft.merchantName;
      }
      if (draft.merchantRif.isNotEmpty) {
        _merchantRifCtrl.text = draft.merchantRif;
      }
      if (draft.invoiceNumber.isNotEmpty) {
        _invoiceNumCtrl.text = draft.invoiceNumber;
      }
      if (draft.controlOrMachine.isNotEmpty) {
        _controlCtrl.text = draft.controlOrMachine;
      }
      if (draft.buyerName.isNotEmpty) _buyerNameCtrl.text = draft.buyerName;
      if (draft.buyerIdOrRif.isNotEmpty) {
        _buyerRifCtrl.text = draft.buyerIdOrRif;
      }
      _exemptCtrl.text = SeniatFormat.portalInput(draft.exemptAmount);
      _base16Ctrl.text = SeniatFormat.portalInput(draft.taxableBase16);
      _vat16Ctrl.text = SeniatFormat.portalInput(draft.vatAmount16);
      _totalCtrl.text = SeniatFormat.portalInput(draft.totalAmount);
      _lineItems = List<InvoiceLineItem>.from(draft.lineItems);
      _selectedItemIndex = null;
      _rawOcrText = draft.rawText;
      if (!_currentBuyerMatchesProfile()) {
        _includeInDeclaration = false;
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final raw = _rawOcrText?.trim() ?? '';
    if (raw.length >= 20) {
      final draft = SeniatReceiptParser.parseText(raw);
      if (draft.invoiceNumber.isNotEmpty) {
        setState(() {
          _selectedDate = draft.date;
          if (draft.merchantName.isNotEmpty) {
            _merchantCtrl.text = draft.merchantName;
          }
          if (draft.merchantRif.isNotEmpty) {
            _merchantRifCtrl.text = draft.merchantRif;
          }
          _invoiceNumCtrl.text = draft.invoiceNumber;
          if (draft.controlOrMachine.isNotEmpty) {
            _controlCtrl.text = draft.controlOrMachine;
          }
          if (draft.buyerName.isNotEmpty) {
            _buyerNameCtrl.text = draft.buyerName;
          }
          if (draft.buyerIdOrRif.isNotEmpty) {
            _buyerRifCtrl.text = draft.buyerIdOrRif;
          }
          if (draft.lineItems.isNotEmpty) {
            _lineItems = List<InvoiceLineItem>.from(draft.lineItems);
          }
          if (draft.totalAmount > 0) {
            _exemptCtrl.text = SeniatFormat.portalInput(draft.exemptAmount);
            _base16Ctrl.text = SeniatFormat.portalInput(draft.taxableBase16);
            _vat16Ctrl.text = SeniatFormat.portalInput(draft.vatAmount16);
            _totalCtrl.text = SeniatFormat.portalInput(draft.totalAmount);
          }
        });
      }
    }

    final record = _buildCandidateRecord();
    final dup = DuplicateInvoiceValidator.findDuplicate(
      candidate: record,
      existingInvoices: widget.existingInvoices,
      ignoreInvoiceId: widget.existing?.id,
    );

    if (dup != null) {
      if (dup.severity == DuplicateSeverity.exact && !dup.canOverride) {
        // La misma foto sí queda bloqueada: es el mismo archivo.
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(Icons.block, color: Colors.red.shade700, size: 36),
            title: const Text('Factura Repetida Bloqueada'),
            content: Text(
              '${dup.reason}\n\n'
              'No se puede meter dos veces la misma factura en el Libro de Compras porque duplicaría ilegalmente el crédito fiscal en el SENIAT.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
        return;
      } else if (dup.severity == DuplicateSeverity.exact) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(Icons.block, color: Colors.red.shade700, size: 36),
            title: const Text('¿Es la misma factura?'),
            content: Text(
              '${dup.reason}\n\n'
              'Si esta compra no es la que ya está guardada, se agrega al libro.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No agregar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('No es la misma, agregarla'),
              ),
            ],
          ),
        );
        if (proceed != true) return;
      } else {
        // Coincidencia probable (sin número de factura pero mismo comercio, fecha y monto)
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(
              Icons.warning_amber_rounded,
              color: Colors.orange.shade800,
              size: 36,
            ),
            title: const Text('¿Es una factura repetida?'),
            content: Text(
              '${dup.reason}\n\n'
              '¿Estás seguro de que es otra compra distinta y no la misma factura repetida?',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar (Es repetida)'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Es otra compra distinta'),
              ),
            ],
          ),
        );
        if (proceed != true) return;
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop(record);
  }

  @override
  Widget build(BuildContext context) {
    final matchesOwner = _currentBuyerMatchesProfile();
    final missingRifDigit = _isMissingRifDigit();
    final duplicateMatch = _currentDuplicateMatch();
    final dateFmt = DateFormat('dd/MM/yyyy');

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null ? 'Nueva Factura SENIAT' : 'Editar Factura',
        ),
        actions: [
          TextButton.icon(
            onPressed: _pasteOcrTextDialog,
            icon: const Icon(Icons.paste, size: 18),
            label: const Text('Pegar texto'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _isAnalyzing
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Leyendo factura y validando que no esté repetida...'),
                ],
              ),
            )
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  // Botones de captura fotográfica y lectura desde Galería
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => _pickAndScan(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt),
                          label: const Text('Tomar Foto'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickAndScan(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library),
                          label: const Text('Leer de Galería'),
                        ),
                      ),
                    ],
                  ),
                  if (_extractionMethod.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Chip(
                        avatar: const Icon(Icons.auto_awesome, size: 16),
                        label: Text('Lectura: $_extractionMethod'),
                      ),
                    ),
                  ],

                  // Vista previa con zoom de la foto de la factura
                  if (_imagePath != null &&
                      !kIsWeb &&
                      File(_imagePath!).existsSync()) ...[
                    const SizedBox(height: 16),
                    Container(
                      height: 240,
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey.shade400),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: InteractiveViewer(
                              minScale: 0.8,
                              maxScale: 5.0,
                              child: Image.file(
                                File(_imagePath!),
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'Pellizca o haz zoom para verificar montos',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  InvoiceItemsPanel(
                    items: _lineItems,
                    selectedIndex: _selectedItemIndex,
                    onSelect: (i) => setState(() => _selectedItemIndex = i),
                  ),
                  const SizedBox(height: 20),

                  // Alerta en vivo si la factura ya existe en el Libro de Compras
                  if (duplicateMatch != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color:
                            duplicateMatch.severity == DuplicateSeverity.exact
                            ? Colors.red.shade100
                            : Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color:
                              duplicateMatch.severity == DuplicateSeverity.exact
                              ? Colors.red.shade700
                              : Colors.orange.shade700,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            duplicateMatch.severity == DuplicateSeverity.exact
                                ? Icons.block
                                : Icons.copy_all,
                            color:
                                duplicateMatch.severity ==
                                    DuplicateSeverity.exact
                                ? Colors.red.shade800
                                : Colors.orange.shade900,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  duplicateMatch.severity ==
                                              DuplicateSeverity.exact &&
                                          !duplicateMatch.canOverride
                                      ? 'FACTURA REPETIDA DETECTADA (NO SE METERÁ AL LIBRO)'
                                      : duplicateMatch.severity ==
                                            DuplicateSeverity.exact
                                      ? 'HAY UNA FACTURA PARECIDA (PUEDES AGREGARLA SI ES OTRA)'
                                      : 'POSIBLE FACTURA REPETIDA EN EL LIBRO',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color:
                                        duplicateMatch.severity ==
                                            DuplicateSeverity.exact
                                        ? Colors.red.shade900
                                        : Colors.orange.shade900,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  duplicateMatch.reason,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color:
                                        duplicateMatch.severity ==
                                            DuplicateSeverity.exact
                                        ? Colors.red.shade900
                                        : Colors.orange.shade900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Alertas inteligentes de titularidad y RIF
                  if (!matchesOwner)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.red.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            color: Colors.red.shade700,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '¡Atención! El RIF/Cédula de esta factura (${_buyerRifCtrl.text}) NO coincide con tu perfil (${widget.profile.rifOrCedula}). En el SENIAT no debes declarar facturas a nombre de otra persona.',
                              style: TextStyle(
                                color: Colors.red.shade900,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (missingRifDigit)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade400),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: Colors.amber.shade900,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Nota SENIAT: El documento muestra cédula (${_buyerRifCtrl.text}) sin el dígito verificador del RIF. En futuras compras pide que impriman tu RIF completo.',
                              style: TextStyle(
                                color: Colors.amber.shade900,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Fecha y Período
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _selectedDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        setState(() => _selectedDate = picked);
                      }
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText:
                            'Fecha de Factura (define el Mes a declarar)',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.calendar_today),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            dateFmt.format(_selectedDate),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'Período ${SeniatFormat.periodKeyFromDate(_selectedDate)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _merchantCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Comercio / Proveedor',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Ingresa el comercio'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _merchantRifCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'RIF Comercio',
                            hintText: 'J-00000000-0',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _invoiceNumCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Nº Factura',
                            hintText: '00001705',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _controlCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Máquina Fiscal / Control',
                            hintText: 'ZZP0009170',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _buyerNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Cliente en Factura',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _buyerRifCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'RIF / C.I. Cliente',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),
                  Text(
                    'Montos Fiscales (Bs.)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _exemptCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) =>
                        _recalculateTotals(recalcVatFromBase: false),
                    decoration: const InputDecoration(
                      labelText: 'Monto Exento (E) → Casilla 30',
                      suffixText: 'Bs.',
                      border: OutlineInputBorder(),
                      helperText: 'Productos exentos sin IVA',
                    ),
                  ),
                  const SizedBox(height: 14),

                  TextFormField(
                    controller: _base16Ctrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) =>
                        _recalculateTotals(recalcVatFromBase: true),
                    decoration: const InputDecoration(
                      labelText: 'Base Imponible 16% (G) → Casilla 33',
                      suffixText: 'Bs.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _vat16Ctrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      _autoCalcVat = false;
                      _recalculateTotals(recalcVatFromBase: false);
                    },
                    decoration: InputDecoration(
                      labelText: 'IVA 16% → Casilla 34',
                      suffixText: 'Bs.',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: 'Recalcular 16% exacto',
                        icon: const Icon(Icons.calculate_outlined),
                        onPressed: () {
                          _autoCalcVat = true;
                          _recalculateTotals(recalcVatFromBase: true);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  TextFormField(
                    controller: _totalCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Total Factura',
                      suffixText: 'Bs.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Incluir en la declaración de este mes',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Desactívalo si la factura está a nombre de otra persona o no deseas declararla.',
                    ),
                    value: _includeInDeclaration,
                    onChanged: (v) => setState(() => _includeInDeclaration = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Con derecho a Crédito Fiscal (Casilla 33)',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Si se desactiva pero se incluye, pasará completa a la Casilla 30 (sin derecho a crédito fiscal).',
                    ),
                    value: _hasFiscalCreditRight,
                    onChanged: _includeInDeclaration
                        ? (v) => setState(() => _hasFiscalCreditRight = v)
                        : null,
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Notas / Descripción opcional',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),

                  FilledButton.icon(
                    onPressed: _save,
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          duplicateMatch?.severity == DuplicateSeverity.exact
                          ? Colors.red.shade700
                          : null,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    icon: Icon(
                      duplicateMatch?.severity == DuplicateSeverity.exact
                          ? Icons.block
                          : Icons.save,
                    ),
                    label: Text(
                      duplicateMatch?.severity == DuplicateSeverity.exact &&
                              duplicateMatch?.canOverride == false
                          ? 'Factura Repetida (No se puede guardar)'
                          : 'Validar y Meter en Libro de Compras',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  const SizedBox(height: 28),
                ],
              ),
            ),
    );
  }
}
