import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/tax_models.dart';
import '../widgets/invoice_items_panel.dart';

class InvoicesTab extends StatelessWidget {
  final String selectedPeriod;
  final List<String> availablePeriods;
  final PeriodConfig periodConfig;
  final Forma30Summary summary;
  final List<InvoiceRecord> periodInvoices;
  final TaxpayerProfile profile;
  final ValueChanged<String> onSelectPeriod;
  final VoidCallback onAddPeriodDialog;
  final VoidCallback onTakePhoto;
  final VoidCallback onPickGallery;
  final VoidCallback onAddManual;
  final ValueChanged<InvoiceRecord> onEditInvoice;
  final void Function(InvoiceRecord invoice, bool include) onToggleInclude;
  final ValueChanged<InvoiceRecord> onDeleteInvoice;
  final VoidCallback onOpenPurchaseBook;
  final VoidCallback onGoToForma30Tab;

  const InvoicesTab({
    super.key,
    required this.selectedPeriod,
    required this.availablePeriods,
    required this.periodConfig,
    required this.summary,
    required this.periodInvoices,
    required this.profile,
    required this.onSelectPeriod,
    required this.onAddPeriodDialog,
    required this.onTakePhoto,
    required this.onPickGallery,
    required this.onAddManual,
    required this.onEditInvoice,
    required this.onToggleInclude,
    required this.onDeleteInvoice,
    required this.onOpenPurchaseBook,
    required this.onGoToForma30Tab,
  });

  @override
  Widget build(BuildContext context) {
    // Más recientes arriba: al subir facturas nuevas no hay que hacer scroll.
    final sorted = [...periodInvoices]
      ..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        if (byDate != 0) return byDate;
        return b.id.compareTo(a.id);
      });
    final dateFmt = DateFormat('dd/MM/yyyy');
    final isClosed = periodConfig.isClosed;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 108),
      children: [
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.date_range),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedPeriod,
                          isExpanded: true,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                          items: availablePeriods
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(
                                    '${SeniatFormat.periodLabel(p)} • ${SeniatFormat.daysInPeriod(p)} días',
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) onSelectPeriod(v);
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Abrir otro mes',
                      onPressed: onAddPeriodDialog,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Vigencia fiscal: ${SeniatFormat.periodRangeDescription(selectedPeriod)}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Colors.black54,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Container(
                      constraints: const BoxConstraints(maxWidth: 340),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isClosed
                            ? Colors.green.shade700
                            : Colors.blue.shade700,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isClosed ? Icons.lock : Icons.lock_open,
                            size: 15,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              periodConfig.statusBannerText(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: onOpenPurchaseBook,
                      icon: const Icon(Icons.menu_book_outlined, size: 18),
                      label: const Text('Ver Libro de Compras'),
                    ),
                    TextButton.icon(
                      onPressed: onGoToForma30Tab,
                      icon: const Icon(Icons.assignment_turned_in, size: 18),
                      label: const Text('Ver Planilla SENIAT →'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF0F2942),
                Colors.blueGrey.shade800,
              ],
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Acumulado Forma 30 ($selectedPeriod)',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    '${summary.includedInvoicesCount} incluidas'
                    '${summary.excludedInvoicesCount > 0 ? ' • ${summary.excludedInvoicesCount} excl.' : ''}',
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 30 (Exento)',
                      value: '${SeniatFormat.bs(summary.casilla30)} Bs.',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 33 (Base 16%)',
                      value: '${SeniatFormat.bs(summary.casilla33)} Bs.',
                    ),
                  ),
                ],
              ),
              const Divider(color: Colors.white24, height: 24),
              Row(
                children: [
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 34 (IVA Mes)',
                      value: '${SeniatFormat.bs(summary.casilla34)} Bs.',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 39 (Total Créditos)',
                      value: '${SeniatFormat.bs(summary.casilla39)} Bs.',
                      highlight: true,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (!isClosed)
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onTakePhoto,
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Cámara'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: onPickGallery,
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Galería'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Registrar factura manual',
                onPressed: onAddManual,
                icon: const Icon(Icons.edit_note),
              ),
            ],
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.green.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.green.shade300),
            ),
            child: Row(
              children: [
                Icon(Icons.verified, color: Colors.green.shade700),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Mes cerrado. Usa "Ver Libro de Compras" o "Declarar SENIAT".',
                    style: TextStyle(
                      color: Colors.green.shade900,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Text(
                'Facturas del mes (${sorted.length})',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ),
            if (sorted.isNotEmpty)
              TextButton(
                onPressed: onOpenPurchaseBook,
                child: const Text('Ver libro completo'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (sorted.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Más recientes arriba. Vista compacta para evitar tanto scroll.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),

        if (sorted.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Icon(
                    Icons.receipt_long,
                    size: 48,
                    color: Colors.grey.shade400,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Aún no hay facturas guardadas en este mes.',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Toma una foto a tu factura para extraer Base Imponible, Exento e IVA automáticamente.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: Colors.black54),
                  ),
                ],
              ),
            ),
          )
        else
          ...sorted.map((inv) {
            final matchesOwner = inv.matchesTaxpayer(profile);
            final hasPhoto = inv.imagePath != null &&
                !kIsWeb &&
                File(inv.imagePath!).existsSync();

            return _CompactInvoiceRow(
              invoice: inv,
              dateLabel: dateFmt.format(inv.date),
              matchesOwner: matchesOwner,
              hasPhoto: hasPhoto,
              isClosed: isClosed,
              onOpen: () {
                showInvoiceItemsSheet(
                  context: context,
                  invoice: inv,
                  onEdit: isClosed ? null : () => onEditInvoice(inv),
                );
              },
              onToggle: (v) => onToggleInclude(inv, v),
              onDelete: () => onDeleteInvoice(inv),
            );
          }),
      ],
    );
  }
}

/// Fila densa: comercio, fecha/factura, montos clave y switch en poco alto.
class _CompactInvoiceRow extends StatelessWidget {
  final InvoiceRecord invoice;
  final String dateLabel;
  final bool matchesOwner;
  final bool hasPhoto;
  final bool isClosed;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  const _CompactInvoiceRow({
    required this.invoice,
    required this.dateLabel,
    required this.matchesOwner,
    required this.hasPhoto,
    required this.isClosed,
    required this.onOpen,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final included = invoice.includeInDeclaration;
    final itemCount = invoice.lineItems.length;

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: !included
              ? Colors.grey.shade300
              : (!matchesOwner ? Colors.red.shade300 : Colors.grey.shade200),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (hasPhoto)
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(
                    File(invoice.imagePath!),
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: included ? Colors.blue.shade50 : Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    Icons.receipt_outlined,
                    size: 20,
                    color: included ? Colors.blue.shade800 : Colors.grey,
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      invoice.merchantName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        decoration:
                            included ? null : TextDecoration.lineThrough,
                        color: included ? null : Colors.grey,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '$dateLabel'
                      '${invoice.invoiceNumber.isNotEmpty ? ' · ${invoice.invoiceNumber}' : ''}'
                      '${itemCount > 0 ? ' · $itemCount art.' : ''}'
                      '${!matchesOwner ? ' · Otro titular' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: !matchesOwner
                            ? Colors.red.shade700
                            : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      itemCount > 0
                          ? invoice.lineItems
                              .take(2)
                              .map((e) => e.description)
                              .join(' · ')
                          : 'E ${SeniatFormat.bs(invoice.exemptAmount)}  ·  '
                              'B ${SeniatFormat.bs(invoice.taxableBase16)}  ·  '
                              'IVA ${SeniatFormat.bs(invoice.vatAmount16)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.black87),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    SeniatFormat.bs(invoice.totalAmount),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: included ? Colors.black : Colors.grey,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isClosed)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                          tooltip: 'Eliminar',
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.redAccent,
                          ),
                          onPressed: onDelete,
                        ),
                      Transform.scale(
                        scale: 0.82,
                        child: Switch(
                          value: included,
                          onChanged: isClosed ? null : onToggle,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _SummaryMetric({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            color: highlight ? Colors.greenAccent.shade200 : Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: highlight ? 16.5 : 15,
          ),
        ),
      ],
    );
  }
}
