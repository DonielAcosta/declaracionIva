import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'models/tax_models.dart';
import 'screens/forma30_tab.dart';
import 'screens/invoice_editor_sheet.dart';
import 'screens/invoices_tab.dart';
import 'screens/purchase_book_screen.dart';
import 'screens/settings_tab.dart';
import 'services/duplicate_validator.dart';
import 'services/seniat_ocr_service.dart';
import 'services/storage_service.dart';
import 'widgets/invoice_items_panel.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es_VE', null);
  runApp(const DeclaradorIvaSeniatApp());
}

class DeclaradorIvaSeniatApp extends StatelessWidget {
  const DeclaradorIvaSeniatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'declaracionIva',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        visualDensity: VisualDensity.standard,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F3D68),
          brightness: Brightness.light,
        ),
        cardTheme: const CardThemeData(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          isDense: false,
          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            minimumSize: const Size(48, 48),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            minimumSize: const Size(48, 48),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          height: 72,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        ),
        listTileTheme: const ListTileThemeData(
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          minVerticalPadding: 12,
        ),
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final StorageService _storage = StorageService();

  bool _loading = true;
  int _tabIndex = 0;
  String _selectedPeriod = '12/2026';

  TaxpayerProfile _profile = const TaxpayerProfile(
    fullName: 'Doniel Alberto Acosta Contreras',
    rifOrCedula: 'V25237858',
  );
  List<InvoiceRecord> _invoices = [];
  Map<String, PeriodConfig> _periods = {};

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final loaded = await _storage.loadState();
    if (!mounted) return;
    setState(() {
      _profile = loaded.profile;
      _invoices = loaded.invoices;
      _periods = Map<String, PeriodConfig>.from(loaded.periods);
      final allPeriods = _computeAvailablePeriods();
      if (!allPeriods.contains(_selectedPeriod) && allPeriods.isNotEmpty) {
        _selectedPeriod = allPeriods.first;
      }
      _loading = false;
    });
  }

  Future<void> _persist() async {
    await _storage.saveState(
      AppRepositoryState(
        profile: _profile,
        invoices: _invoices,
        periods: _periods,
      ),
    );
  }

  List<String> _computeAvailablePeriods() {
    final keys = <String>{
      ..._periods.keys,
      ..._invoices.map((i) => i.periodKey),
      SeniatFormat.periodKeyFromDate(DateTime.now()),
    };
    final list = keys.toList()
      ..sort((a, b) {
        final pa = a.split('/');
        final pb = b.split('/');
        final ya = int.tryParse(pa.length == 2 ? pa[1] : '0') ?? 0;
        final yb = int.tryParse(pb.length == 2 ? pb[1] : '0') ?? 0;
        if (ya != yb) return yb.compareTo(ya);
        final ma = int.tryParse(pa.first) ?? 0;
        final mb = int.tryParse(pb.first) ?? 0;
        return mb.compareTo(ma);
      });
    return list;
  }

  PeriodConfig _configFor(String periodKey) {
    return _periods[periodKey] ?? PeriodConfig(periodKey: periodKey);
  }

  List<InvoiceRecord> _invoicesFor(String periodKey) {
    return _invoices.where((i) => i.periodKey == periodKey).toList();
  }

  Future<void> _captureFromCamera() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 100,
      maxWidth: 2600,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (picked == null || !mounted) return;
    await _processSinglePickedFile(picked);
  }

  /// Permite seleccionar 1 o varias facturas desde la Galería, leerlas por OCR
  /// y validar que ninguna esté repetida antes de meterlas en el Libro de Compras.
  Future<void> _importFromGallery() async {
    final picker = ImagePicker();
    List<XFile> pickedFiles = [];
    try {
      pickedFiles = await picker.pickMultiImage(
        imageQuality: 100,
        maxWidth: 2600,
      );
    } catch (_) {
      final single = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 100,
        maxWidth: 2600,
      );
      if (single != null) pickedFiles = [single];
    }

    if (pickedFiles.isEmpty || !mounted) return;

    if (pickedFiles.length == 1) {
      await _processSinglePickedFile(pickedFiles.first);
      return;
    }

    await _processBatchGalleryFiles(pickedFiles);
  }

  Future<void> _processSinglePickedFile(XFile picked) async {
    // 1. Validar de inmediato si el mismo archivo de foto ya fue subido antes
    final hash = await _storage.computeImageSha256(picked.path);
    if (!mounted) return;

    if (hash != null && hash.isNotEmpty) {
      final existingSamePhoto = _invoices
          .where((inv) => inv.imageSha256 == hash)
          .firstOrNull;
      if (existingSamePhoto != null) {
        await _showDuplicateBlockedDialog(
          'Esta misma imagen ya fue registrada en el Libro de Compras:\n\n'
          '• Comercio: ${existingSamePhoto.merchantName}\n'
          '• Factura Nº: ${existingSamePhoto.invoiceNumber.isEmpty ? "S/N" : existingSamePhoto.invoiceNumber}\n'
          '• Total: ${SeniatFormat.bs(existingSamePhoto.totalAmount)} Bs. (${existingSamePhoto.periodKey})',
        );
        return;
      }
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(
              child: Text(
                'Leyendo factura y validando que no esté repetida...',
              ),
            ),
          ],
        ),
      ),
    );

    String savedPath = picked.path;
    ParsedReceiptDraft? draft;
    try {
      savedPath = await _storage.persistReceiptImage(picked.path);
      draft = await SeniatOcrService.analyzeReceiptImage(
        imagePath: savedPath,
        geminiApiKey: _profile.geminiApiKey,
      );
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    if (!mounted) return;
    await _openEditor(
      initialImagePath: savedPath,
      initialImageSha256: hash,
      initialDraft: draft,
    );
  }

  Future<void> _processBatchGalleryFiles(List<XFile> files) async {
    final progressNotifier = ValueNotifier<String>(
      'Analizando factura 1 de ${files.length}...',
    );

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: const Text('Importando desde Galería'),
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: progressNotifier,
                builder: (_, msg, _) => Text(msg),
              ),
            ),
          ],
        ),
      ),
    );

    final added = <InvoiceRecord>[];
    final rejectedReasons = <String>[];
    final manualFallbackQueue = <(String, String?, ParsedReceiptDraft)>[];
    final workingPool = [..._invoices];

    try {
      for (var i = 0; i < files.length; i++) {
        progressNotifier.value =
            'Leyendo y validando factura ${i + 1} de ${files.length}...';
        final file = files[i];
        final hash = await _storage.computeImageSha256(file.path);
        final savedPath = await _storage.persistReceiptImage(file.path);
        final draft = await SeniatOcrService.analyzeReceiptImage(
          imagePath: savedPath,
          geminiApiKey: _profile.geminiApiKey,
        );

        // Construye registro candidato para verificar duplicidad
        final tempCandidate = InvoiceRecord(
          id: 'batch-${DateTime.now().microsecondsSinceEpoch}-$i',
          date: draft.date,
          invoiceNumber: draft.invoiceNumber,
          controlOrMachine: draft.controlOrMachine,
          merchantName: draft.merchantName.isEmpty
              ? 'Factura Galería #${i + 1}'
              : draft.merchantName,
          merchantRif: draft.merchantRif,
          buyerName: draft.buyerName.isEmpty
              ? _profile.fullName
              : draft.buyerName,
          buyerIdOrRif: draft.buyerIdOrRif.isEmpty
              ? _profile.rifOrCedula
              : draft.buyerIdOrRif,
          exemptAmount: draft.exemptAmount,
          taxableBase16: draft.taxableBase16,
          vatAmount16: draft.vatAmount16,
          totalAmount: draft.totalAmount,
          imagePath: savedPath,
          imageSha256: hash,
          rawOcrText: draft.rawText,
          lineItems: draft.lineItems,
        );

        final matchesOwner = tempCandidate.matchesTaxpayer(_profile);
        final candidate = tempCandidate.copyWith(
          includeInDeclaration: matchesOwner,
          hasFiscalCreditRight: matchesOwner,
        );

        final dup = DuplicateInvoiceValidator.findDuplicate(
          candidate: candidate,
          existingInvoices: workingPool,
        );

        if (dup != null) {
          rejectedReasons.add('• Foto #${i + 1}: ${dup.reason}');
          continue;
        }

        // Si en PC no hay OCR local ni montos extraídos, la encola para revisión asistida con la foto
        if (candidate.totalAmount <= 0 && draft.rawText.isEmpty) {
          manualFallbackQueue.add((savedPath, hash, draft));
          continue;
        }

        workingPool.add(candidate);
        added.add(candidate);
      }
    } finally {
      progressNotifier.dispose();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    if (added.isNotEmpty) {
      setState(() {
        _invoices.addAll(added);
        for (final inv in added) {
          _periods.putIfAbsent(
            inv.periodKey,
            () => PeriodConfig(periodKey: inv.periodKey),
          );
        }
        _selectedPeriod = added.last.periodKey;
      });
      await _persist();
    }

    // Si alguna foto en escritorio requería completar montos manualmente, abre el editor con su foto
    if (mounted && manualFallbackQueue.isNotEmpty) {
      for (final item in manualFallbackQueue) {
        await _openEditor(
          initialImagePath: item.$1,
          initialImageSha256: item.$2,
          initialDraft: item.$3,
        );
      }
    }

    if (!mounted) return;
    if (added.isNotEmpty || rejectedReasons.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Resultado de Lectura desde Galería'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '✅ Facturas nuevas agregadas al Libro: ${added.length}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green.shade800,
                  ),
                ),
                if (rejectedReasons.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    '🚫 Facturas repetidas bloqueadas (${rejectedReasons.length}):',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.red.shade800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...rejectedReasons.map(
                    (r) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(r, style: const TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Aceptar'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _showDuplicateBlockedDialog(String details) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.block, color: Colors.red.shade700, size: 36),
        title: const Text('Factura Repetida Detectada'),
        content: Text(details),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('No agregar'),
          ),
        ],
      ),
    );
  }

  Future<void> _openEditor({
    InvoiceRecord? existing,
    String? initialImagePath,
    String? initialImageSha256,
    ParsedReceiptDraft? initialDraft,
  }) async {
    final result = await Navigator.of(context).push<InvoiceRecord>(
      MaterialPageRoute(
        builder: (_) => InvoiceEditorSheet(
          profile: _profile,
          storageService: _storage,
          existingInvoices: _invoices,
          existing: existing,
          initialImagePath: initialImagePath,
          initialImageSha256: initialImageSha256,
          initialDraft: initialDraft,
        ),
      ),
    );

    if (result == null) return;

    setState(() {
      final idx = _invoices.indexWhere((i) => i.id == result.id);
      if (idx >= 0) {
        _invoices[idx] = result;
      } else {
        _invoices.add(result);
      }
      _selectedPeriod = result.periodKey;
      _periods.putIfAbsent(
        result.periodKey,
        () => PeriodConfig(periodKey: result.periodKey),
      );
    });
    await _persist();
  }

  Future<void> _addPeriodDialog() async {
    final ctrl = TextEditingController(text: '01/2027');
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abrir Período Mensual'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Mes y Año (MM/AAAA)',
            hintText: '01/2027',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Abrir Mes'),
          ),
        ],
      ),
    );

    if (created == null ||
        !RegExp(r'^(0[1-9]|1[0-2])/\d{4}$').hasMatch(created)) {
      return;
    }

    setState(() {
      _periods.putIfAbsent(created, () => PeriodConfig(periodKey: created));
      _selectedPeriod = created;
    });
    await _persist();
  }

  Future<void> _deleteInvoiceNow(InvoiceRecord inv) async {
    setState(() {
      _invoices.removeWhere((e) => e.id == inv.id);
    });
    await _persist();
  }

  Future<bool> _confirmAndDeleteInvoice(InvoiceRecord inv) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar factura'),
        content: Text(
          '¿Eliminar la factura de ${inv.merchantName} (${SeniatFormat.bs(inv.totalAmount)} Bs.)?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _deleteInvoiceNow(inv);
      return true;
    }
    return false;
  }

  Future<void> _toggleInvoiceInclude(InvoiceRecord inv, bool include) async {
    setState(() {
      final idx = _invoices.indexWhere((e) => e.id == inv.id);
      if (idx >= 0) {
        _invoices[idx] = inv.copyWith(includeInDeclaration: include);
      }
    });
    await _persist();
  }

  void _openPurchaseBook() {
    final currentConfig = _configFor(_selectedPeriod);
    final currentInvoices = _invoicesFor(_selectedPeriod);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PurchaseBookScreen(
          selectedPeriod: _selectedPeriod,
          periodInvoices: currentInvoices,
          profile: _profile,
          periodConfig: currentConfig,
          isClosed: currentConfig.isClosed,
          onEditInvoice: (inv) {
            Navigator.of(context).pop();
            showInvoiceItemsSheet(
              context: context,
              invoice: inv,
              onEdit: currentConfig.isClosed
                  ? null
                  : () => _openEditor(existing: inv),
            );
          },
          onToggleInclude:
              currentConfig.isClosed ? null : _toggleInvoiceInclude,
          onDeleteInvoice: currentConfig.isClosed
              ? null
              : (inv) async {
                  final ok = await _confirmAndDeleteInvoice(inv);
                  return ok;
                },
        ),
      ),
    );
  }

  Future<void> _showCaptureChoiceSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                leading: const CircleAvatar(child: Icon(Icons.camera_alt)),
                title: const Text('Tomar Foto con la Cámara'),
                subtitle: const Text(
                  'Fotografía una factura física al instante',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _captureFromCamera();
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                leading: const CircleAvatar(child: Icon(Icons.photo_library)),
                title: const Text('Leer Facturas desde Galería (1 o varias)'),
                subtitle: const Text(
                  'Importa fotos guardadas y bloquea automáticamente repetidas',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _importFromGallery();
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                leading: const CircleAvatar(child: Icon(Icons.edit_note)),
                title: const Text('Registrar Factura Manualmente'),
                subtitle: const Text('Escribe o pega los datos de la factura'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openEditor();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final availablePeriods = _computeAvailablePeriods();
    final currentConfig = _configFor(_selectedPeriod);
    final currentInvoices = _invoicesFor(_selectedPeriod);
    final summary = Forma30Summary.calculate(
      periodKey: _selectedPeriod,
      periodInvoices: currentInvoices,
      config: currentConfig,
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F2942),
        foregroundColor: Colors.white,
        toolbarHeight: 64,
        titleSpacing: 16,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'IVA SENIAT • Forma 30',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 2),
            Text(
              'Captura, Galería Anti-Duplicados y Cierre Mensual',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          InvoicesTab(
            selectedPeriod: _selectedPeriod,
            availablePeriods: availablePeriods,
            periodConfig: currentConfig,
            summary: summary,
            periodInvoices: currentInvoices,
            profile: _profile,
            onSelectPeriod: (p) => setState(() => _selectedPeriod = p),
            onAddPeriodDialog: _addPeriodDialog,
            onTakePhoto: _captureFromCamera,
            onPickGallery: _importFromGallery,
            onAddManual: () => _openEditor(),
            onEditInvoice: (inv) => _openEditor(existing: inv),
            onToggleInclude: _toggleInvoiceInclude,
            onDeleteInvoice: (inv) {
              _confirmAndDeleteInvoice(inv);
            },
            onOpenPurchaseBook: _openPurchaseBook,
            onGoToForma30Tab: () => setState(() => _tabIndex = 1),
          ),
          Forma30Tab(
            selectedPeriod: _selectedPeriod,
            availablePeriods: availablePeriods,
            periodConfig: currentConfig,
            summary: summary,
            periodInvoices: currentInvoices,
            onSelectPeriod: (p) => setState(() => _selectedPeriod = p),
            onUpdatePeriodConfig: (updated) async {
              setState(() {
                _periods[updated.periodKey] = updated;
              });
              await _persist();
            },
            onOpenPurchaseBook: _openPurchaseBook,
          ),
          SettingsTab(
            profile: _profile,
            onSaveProfile: (updated) async {
              setState(() => _profile = updated);
              await _persist();
            },
            onRestoreDemoData: () async {
              final seeded = StorageService.buildInitialSeedData();
              setState(() {
                _profile = seeded.profile.copyWith(
                  geminiApiKey: _profile.geminiApiKey,
                );
                _invoices = seeded.invoices;
                _periods = Map<String, PeriodConfig>.from(seeded.periods);
                _selectedPeriod = '12/2026';
                _tabIndex = 0;
              });
              await _persist();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content:
                      Text('Facturas de 12/2026 restauradas correctamente'),
                ),
              );
            },
            onClearAllInvoices: () async {
              setState(() {
                _invoices = [];
                _periods = {
                  _selectedPeriod: PeriodConfig(periodKey: _selectedPeriod),
                };
              });
              await _persist();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Historial de facturas vaciado')),
              );
            },
          ),
        ],
      ),
      floatingActionButton: (_tabIndex == 0 && !currentConfig.isClosed)
          ? FloatingActionButton.extended(
              onPressed: _showCaptureChoiceSheet,
              icon: const Icon(Icons.add_a_photo),
              label: const Text('Agregar Factura'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Facturas Mes',
          ),
          NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check),
            label: 'Declarar SENIAT',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Contribuyente',
          ),
        ],
      ),
    );
  }
}
