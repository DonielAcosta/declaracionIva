import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/tax_models.dart';

/// Vista compacta del Libro de Compras del período (tipo planilla / ledger).
class PurchaseBookScreen extends StatefulWidget {
  final String selectedPeriod;
  final List<InvoiceRecord> periodInvoices;
  final TaxpayerProfile profile;
  final PeriodConfig periodConfig;
  final bool isClosed;
  final ValueChanged<InvoiceRecord>? onEditInvoice;
  final void Function(InvoiceRecord invoice, bool include)? onToggleInclude;
  final Future<bool> Function(InvoiceRecord invoice)? onDeleteInvoice;

  const PurchaseBookScreen({
    super.key,
    required this.selectedPeriod,
    required this.periodInvoices,
    required this.profile,
    required this.periodConfig,
    required this.isClosed,
    this.onEditInvoice,
    this.onToggleInclude,
    this.onDeleteInvoice,
  });

  @override
  State<PurchaseBookScreen> createState() => _PurchaseBookScreenState();
}

class _PurchaseBookScreenState extends State<PurchaseBookScreen> {
  late List<InvoiceRecord> _invoices;

  @override
  void initState() {
    super.initState();
    _invoices = List<InvoiceRecord>.from(widget.periodInvoices);
  }

  @override
  void didUpdateWidget(covariant PurchaseBookScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.periodInvoices != widget.periodInvoices) {
      _invoices = List<InvoiceRecord>.from(widget.periodInvoices);
    }
  }

  Forma30Summary get _summary => Forma30Summary.calculate(
        periodKey: widget.selectedPeriod,
        periodInvoices: _invoices,
        config: widget.periodConfig,
      );

  void _copyLedger(BuildContext context) {
    final dateFmt = DateFormat('dd/MM/yyyy');
    final sorted = [..._invoices]..sort((a, b) => a.date.compareTo(b.date));
    final summary = _summary;
    final buffer = StringBuffer()
      ..writeln('LIBRO DE COMPRAS — Período ${widget.selectedPeriod}')
      ..writeln(
        'Fecha\tFactura\tProveedor\tRIF\tExento\tBase 16%\tIVA 16%\tTotal\tIncluye',
      );
    for (final inv in sorted) {
      buffer.writeln(
        '${dateFmt.format(inv.date)}\t'
        '${inv.invoiceNumber}\t'
        '${inv.merchantName}\t'
        '${inv.merchantRif}\t'
        '${SeniatFormat.portalInput(inv.exemptAmount)}\t'
        '${SeniatFormat.portalInput(inv.taxableBase16)}\t'
        '${SeniatFormat.portalInput(inv.vatAmount16)}\t'
        '${SeniatFormat.portalInput(inv.totalAmount)}\t'
        '${inv.includeInDeclaration ? "SI" : "NO"}',
      );
    }
    buffer
      ..writeln('-----------------------------------------')
      ..writeln(
        'TOTALES (incluidas)\t\t\t\t'
        '${SeniatFormat.portalInput(summary.casilla30)}\t'
        '${SeniatFormat.portalInput(summary.casilla33)}\t'
        '${SeniatFormat.portalInput(summary.casilla34)}\t'
        '${SeniatFormat.portalInput(summary.casilla35)}',
      );

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Libro de Compras copiado al portapapeles')),
    );
  }

  void _toggle(InvoiceRecord inv, bool include) {
    setState(() {
      final idx = _invoices.indexWhere((e) => e.id == inv.id);
      if (idx >= 0) {
        _invoices[idx] = inv.copyWith(includeInDeclaration: include);
      }
    });
    widget.onToggleInclude?.call(inv, include);
  }

  Future<void> _delete(InvoiceRecord inv) async {
    final deleted = await widget.onDeleteInvoice?.call(inv) ?? false;
    if (!deleted || !mounted) return;
    setState(() {
      _invoices.removeWhere((e) => e.id == inv.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd/MM/yyyy');
    final sorted = [..._invoices]..sort((a, b) => a.date.compareTo(b.date));
    final summary = _summary;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F2942),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Libro de Compras',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            Text(
              'Período ${widget.selectedPeriod} • ${sorted.length} factura${sorted.length == 1 ? '' : 's'}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Copiar libro completo',
            onPressed: sorted.isEmpty ? null : () => _copyLedger(context),
            icon: const Icon(Icons.copy_all_outlined),
          ),
        ],
      ),
      body: sorted.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No hay facturas en este período.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: const Color(0xFF0F2942),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Incluidas: ${summary.includedInvoicesCount}'
                          '${summary.excludedInvoicesCount > 0 ? '  •  Excluidas: ${summary.excludedInvoicesCount}' : ''}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      Text(
                        'IVA: ${SeniatFormat.bs(summary.casilla34)} Bs.',
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
                    itemCount: sorted.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      if (index == sorted.length) {
                        return _LedgerTotalsRow(summary: summary);
                      }
                      final inv = sorted[index];
                      final matchesOwner = inv.matchesTaxpayer(widget.profile);
                      return _LedgerRow(
                        index: index + 1,
                        invoice: inv,
                        dateLabel: dateFmt.format(inv.date),
                        matchesOwner: matchesOwner,
                        isClosed: widget.isClosed,
                        onTap: widget.isClosed || widget.onEditInvoice == null
                            ? null
                            : () => widget.onEditInvoice!(inv),
                        onToggle: widget.isClosed ||
                                widget.onToggleInclude == null
                            ? null
                            : (v) => _toggle(inv, v),
                        onDelete:
                            widget.isClosed || widget.onDeleteInvoice == null
                                ? null
                                : () => _delete(inv),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  final int index;
  final InvoiceRecord invoice;
  final String dateLabel;
  final bool matchesOwner;
  final bool isClosed;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onDelete;

  const _LedgerRow({
    required this.index,
    required this.invoice,
    required this.dateLabel,
    required this.matchesOwner,
    required this.isClosed,
    this.onTap,
    this.onToggle,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final included = invoice.includeInDeclaration;
    return Material(
      color: !included
          ? Colors.grey.shade100
          : (!matchesOwner ? Colors.red.shade50 : Colors.white),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: !matchesOwner && included
                  ? Colors.red.shade300
                  : Colors.grey.shade300,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      '$index',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      invoice.merchantName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        decoration: included ? null : TextDecoration.lineThrough,
                        color: included ? Colors.black87 : Colors.grey,
                      ),
                    ),
                  ),
                  Text(
                    SeniatFormat.bs(invoice.totalAmount),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: included ? Colors.black : Colors.grey,
                    ),
                  ),
                  if (onToggle != null)
                    Transform.scale(
                      scale: 0.85,
                      child: Switch(
                        value: included,
                        onChanged: onToggle,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    )
                  else
                    const SizedBox(width: 8),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 22),
                child: Text(
                  '$dateLabel'
                  '${invoice.invoiceNumber.isNotEmpty ? '  ·  Fact. ${invoice.invoiceNumber}' : ''}'
                  '${invoice.merchantRif.isNotEmpty ? '  ·  ${invoice.merchantRif}' : ''}'
                  '${!matchesOwner ? '  ·  Otro titular' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: !matchesOwner ? Colors.red.shade700 : Colors.black54,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 22, right: 4),
                child: Row(
                  children: [
                    _Amt('Exento', invoice.exemptAmount),
                    _Amt('Base', invoice.taxableBase16),
                    _Amt('IVA', invoice.vatAmount16),
                    if (onDelete != null && !isClosed)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        tooltip: 'Eliminar',
                        icon: const Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        onPressed: onDelete,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Amt extends StatelessWidget {
  final String label;
  final double amount;

  const _Amt(this.label, this.amount);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Text(
        '$label ${SeniatFormat.bs(amount)}',
        style: const TextStyle(fontSize: 11, color: Colors.black87),
      ),
    );
  }
}

class _LedgerTotalsRow extends StatelessWidget {
  final Forma30Summary summary;

  const _LedgerTotalsRow({required this.summary});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0F2942),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'TOTALES DEL PERÍODO (facturas incluidas)',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _TotalCell('Casilla 30', summary.casilla30),
              _TotalCell('Casilla 33', summary.casilla33),
              _TotalCell('Casilla 34', summary.casilla34, highlight: true),
            ],
          ),
        ],
      ),
    );
  }
}

class _TotalCell extends StatelessWidget {
  final String label;
  final double value;
  final bool highlight;

  const _TotalCell(this.label, this.value, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white60, fontSize: 10.5),
          ),
          Text(
            '${SeniatFormat.bs(value)} Bs.',
            style: TextStyle(
              color: highlight ? Colors.greenAccent.shade200 : Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}
