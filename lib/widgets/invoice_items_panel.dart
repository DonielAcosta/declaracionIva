import 'package:flutter/material.dart';

import '../models/tax_models.dart';
import '../services/seniat_ocr_service.dart';

/// Resuelve artículos guardados o los relee del OCR crudo si aún no estaban.
List<InvoiceLineItem> resolveInvoiceLineItems(InvoiceRecord invoice) {
  if (invoice.lineItems.isNotEmpty) return invoice.lineItems;
  final raw = invoice.rawOcrText;
  if (raw == null || raw.trim().isEmpty) return const [];
  return SeniatReceiptParser.parseText(raw).lineItems;
}

/// Lista seleccionable de artículos leídos de la factura (descripción + precio).
class InvoiceItemsPanel extends StatelessWidget {
  final List<InvoiceLineItem> items;
  final int? selectedIndex;
  final ValueChanged<int?>? onSelect;
  final bool compact;

  const InvoiceItemsPanel({
    super.key,
    required this.items,
    this.selectedIndex,
    this.onSelect,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: const Text(
          'Sin artículos detectados en esta factura. '
          'Al fotografiar o pegar el texto del ticket se listarán aquí los productos y precios.',
          style: TextStyle(fontSize: 13, color: Colors.black54, height: 1.35),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, compact ? 10 : 14, 14, 8),
            child: Row(
              children: [
                Icon(
                  Icons.shopping_basket_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Artículos de la factura (${items.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ...List.generate(items.length, (index) {
            final item = items[index];
            final selected = selectedIndex == index;
            return InkWell(
              onTap: onSelect == null
                  ? null
                  : () => onSelect!(selected ? null : index),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: compact ? 8 : 10,
                ),
                color: selected
                    ? Theme.of(context).colorScheme.primaryContainer.withValues(
                        alpha: 0.55,
                      )
                    : null,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: selected ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.description,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: compact ? 13 : 14,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _metaLine(item),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${SeniatFormat.bs(item.amount)} Bs.',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: compact ? 13 : 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _TaxBadge(taxCode: item.taxCode),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
          if (selectedIndex != null &&
              selectedIndex! >= 0 &&
              selectedIndex! < items.length)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary.withValues(
                        alpha: 0.35,
                      ),
                ),
              ),
              child: _SelectedItemDetail(item: items[selectedIndex!]),
            ),
        ],
      ),
    );
  }

  String _metaLine(InvoiceLineItem item) {
    final parts = <String>[];
    if (item.quantity > 0 && item.quantity != 1.0) {
      parts.add('Cant. ${SeniatFormat.bs(item.quantity)}');
    } else if (item.quantity == 1.0) {
      parts.add('Cant. 1');
    }
    if (item.unitPrice > 0) {
      parts.add('P.unit. ${SeniatFormat.bs(item.unitPrice)}');
    }
    parts.add(item.taxLabel);
    return parts.join(' · ');
  }
}

class _TaxBadge extends StatelessWidget {
  final String taxCode;

  const _TaxBadge({required this.taxCode});

  @override
  Widget build(BuildContext context) {
    final code = taxCode.toUpperCase();
    Color bg;
    Color fg;
    String label;
    switch (code) {
      case 'E':
        bg = Colors.blue.shade50;
        fg = Colors.blue.shade800;
        label = 'E';
      case 'G':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        label = 'G 16%';
      case 'A':
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade900;
        label = 'A';
      case 'R':
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        label = 'R';
      default:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade700;
        label = '—';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
          color: fg,
        ),
      ),
    );
  }
}

class _SelectedItemDetail extends StatelessWidget {
  final InvoiceLineItem item;

  const _SelectedItemDetail({required this.item});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Detalle del artículo seleccionado',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.black54,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          item.description,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            _DetailChip(
              label: 'Cantidad',
              value: SeniatFormat.bs(item.quantity),
            ),
            if (item.unitPrice > 0)
              _DetailChip(
                label: 'Precio unitario',
                value: '${SeniatFormat.bs(item.unitPrice)} Bs.',
              ),
            _DetailChip(
              label: 'Monto',
              value: '${SeniatFormat.bs(item.amount)} Bs.',
            ),
            _DetailChip(label: 'Alícuota', value: item.taxLabel),
          ],
        ),
      ],
    );
  }
}

class _DetailChip extends StatelessWidget {
  final String label;
  final String value;

  const _DetailChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ],
    );
  }
}

/// Bottom sheet rápido al tocar una factura en la lista.
Future<void> showInvoiceItemsSheet({
  required BuildContext context,
  required InvoiceRecord invoice,
  VoidCallback? onEdit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      return _InvoiceItemsSheetBody(invoice: invoice, onEdit: onEdit);
    },
  );
}

class _InvoiceItemsSheetBody extends StatefulWidget {
  final InvoiceRecord invoice;
  final VoidCallback? onEdit;

  const _InvoiceItemsSheetBody({
    required this.invoice,
    this.onEdit,
  });

  @override
  State<_InvoiceItemsSheetBody> createState() => _InvoiceItemsSheetBodyState();
}

class _InvoiceItemsSheetBodyState extends State<_InvoiceItemsSheetBody> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    final items = resolveInvoiceLineItems(inv);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text(
              inv.merchantName,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            const SizedBox(height: 4),
            Text(
              'Fact. ${inv.invoiceNumber.isEmpty ? "S/N" : inv.invoiceNumber}'
              ' · Total ${SeniatFormat.bs(inv.totalAmount)} Bs.',
              style: const TextStyle(color: Colors.black54, fontSize: 13),
            ),
            const SizedBox(height: 14),
            InvoiceItemsPanel(
              items: items,
              selectedIndex: _selected,
              onSelect: (i) => setState(() => _selected = i),
            ),
            if (widget.onEdit != null) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onEdit!();
                  },
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Abrir / editar factura'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
