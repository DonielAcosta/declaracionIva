import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/tax_models.dart';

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
    required this.onGoToForma30Tab,
  });

  @override
  Widget build(BuildContext context) {
    final sorted = [...periodInvoices]
      ..sort((a, b) => a.date.compareTo(b.date));
    final dateFmt = DateFormat('dd/MM/yyyy');
    final isClosed = periodConfig.isClosed;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        // Selector de período mensual y estado (Abierto vs Mes Cerrado)
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.date_range),
                    const SizedBox(width: 8),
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
                const SizedBox(height: 6),
                Text(
                  'Vigencia fiscal: ${SeniatFormat.periodRangeDescription(selectedPeriod)}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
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
                            size: 14,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              periodConfig.statusBannerText(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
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
        const SizedBox(height: 12),

        // Tarjeta resumen rápido de Casillas SENIAT del período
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Acumulado Forma 30 ($selectedPeriod)',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    '${summary.includedInvoicesCount} incluidas'
                    '${summary.excludedInvoicesCount > 0 ? ' • ${summary.excludedInvoicesCount} excl.' : ''}',
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 30 (Exento)',
                      value: '${SeniatFormat.bs(summary.casilla30)} Bs.',
                    ),
                  ),
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 33 (Base 16%)',
                      value: '${SeniatFormat.bs(summary.casilla33)} Bs.',
                    ),
                  ),
                ],
              ),
              const Divider(color: Colors.white24, height: 20),
              Row(
                children: [
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Casilla 34 (IVA Mes)',
                      value: '${SeniatFormat.bs(summary.casilla34)} Bs.',
                    ),
                  ),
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

        // Botones rápidos de captura de factura (Cámara y Lectura desde Galería)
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
                flex: 2,
                child: FilledButton.tonalIcon(
                  onPressed: onPickGallery,
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Leer de Galería (1 o varias)'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Agregar factura manual',
                onPressed: onAddManual,
                icon: const Icon(Icons.edit_note),
              ),
            ],
          )
        else
          Container(
            padding: const EdgeInsets.all(12),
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
                    'Este mes está cerrado para evitar cambios accidentales. Ve a "Declarar SENIAT" para copiar los montos o reabrir el mes.',
                    style: TextStyle(
                      color: Colors.green.shade900,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 18),
        Text(
          'Libro de Compras ($selectedPeriod)',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),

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

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: !inv.includeInDeclaration
                      ? Colors.grey.shade300
                      : (!matchesOwner
                          ? Colors.red.shade300
                          : Colors.transparent),
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: isClosed ? null : () => onEditInvoice(inv),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (hasPhoto)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(
                                File(inv.imagePath!),
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: inv.includeInDeclaration
                                    ? Colors.blue.shade50
                                    : Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.receipt_outlined,
                                color: inv.includeInDeclaration
                                    ? Colors.blue.shade800
                                    : Colors.grey,
                              ),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  inv.merchantName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14.5,
                                    decoration: inv.includeInDeclaration
                                        ? null
                                        : TextDecoration.lineThrough,
                                    color: inv.includeInDeclaration
                                        ? null
                                        : Colors.grey,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${dateFmt.format(inv.date)}'
                                  '${inv.invoiceNumber.isNotEmpty ? ' • Fact. ${inv.invoiceNumber}' : ''}'
                                  '${inv.controlOrMachine.isNotEmpty ? ' • ${inv.controlOrMachine}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.black54,
                                  ),
                                ),
                                if (inv.buyerName.isNotEmpty ||
                                    inv.buyerIdOrRif.isNotEmpty)
                                  Text(
                                    'Titular: ${inv.buyerName} (${inv.buyerIdOrRif})',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: matchesOwner
                                          ? Colors.black54
                                          : Colors.red.shade700,
                                      fontWeight: matchesOwner
                                          ? FontWeight.normal
                                          : FontWeight.bold,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Switch(
                            value: inv.includeInDeclaration,
                            onChanged: isClosed
                                ? null
                                : (val) => onToggleInclude(inv, val),
                          ),
                        ],
                      ),
                      if (!matchesOwner) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Otro titular (${inv.buyerIdOrRif}) — No declarar en tu SENIAT',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.red.shade800,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const Divider(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MiniAmount(
                            label: 'Exento (30)',
                            amount: inv.exemptAmount,
                          ),
                          _MiniAmount(
                            label: 'Base 16% (33)',
                            amount: inv.taxableBase16,
                          ),
                          _MiniAmount(
                            label: 'IVA 16% (34)',
                            amount: inv.vatAmount16,
                          ),
                          _MiniAmount(
                            label: 'Total',
                            amount: inv.totalAmount,
                            bold: true,
                          ),
                          if (!isClosed)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Eliminar factura',
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 19,
                                color: Colors.redAccent,
                              ),
                              onPressed: () => onDeleteInvoice(inv),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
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
          style: const TextStyle(color: Colors.white60, fontSize: 11.5),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: highlight ? Colors.greenAccent.shade200 : Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: highlight ? 16 : 14.5,
          ),
        ),
      ],
    );
  }
}

class _MiniAmount extends StatelessWidget {
  final String label;
  final double amount;
  final bool bold;

  const _MiniAmount({
    required this.label,
    required this.amount,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: Colors.black54),
        ),
        Text(
          SeniatFormat.bs(amount),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: bold ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
