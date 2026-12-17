import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/tax_models.dart';

class Forma30Tab extends StatelessWidget {
  final String selectedPeriod;
  final List<String> availablePeriods;
  final PeriodConfig periodConfig;
  final Forma30Summary summary;
  final List<InvoiceRecord> periodInvoices;
  final ValueChanged<String> onSelectPeriod;
  final ValueChanged<PeriodConfig> onUpdatePeriodConfig;
  final VoidCallback onOpenPurchaseBook;

  const Forma30Tab({
    super.key,
    required this.selectedPeriod,
    required this.availablePeriods,
    required this.periodConfig,
    required this.summary,
    required this.periodInvoices,
    required this.onSelectPeriod,
    required this.onUpdatePeriodConfig,
    required this.onOpenPurchaseBook,
  });

  Future<void> _handleCloseToggle(BuildContext context) async {
    final isClosed = periodConfig.isClosed;
    final calendarClosed = periodConfig.isClosedByCalendar();
    final totalDays = periodConfig.daysInMonth;
    final closeDt = periodConfig.closingDate;
    final closeStr =
        '${closeDt.day.toString().padLeft(2, '0')}/${closeDt.month.toString().padLeft(2, '0')}/${closeDt.year}';

    if (isClosed) {
      // Si estaba cerrado anticipadamente y el mes sigue abierto, vuelve a modo automático (abierto hasta día 28/29/30/31)
      if (!calendarClosed) {
        onUpdatePeriodConfig(
          periodConfig.copyWith(manualCloseOverride: null, closedAt: null),
        );
      } else {
        // El mes ya venció por calendario (pasó el día 28/29/30/31), permite reabrir temporalmente para agregar factura olvidada
        onUpdatePeriodConfig(
          periodConfig.copyWith(manualCloseOverride: false),
        );
      }
      return;
    }

    // Si el mes ya venció por calendario y estaba reabierto manualmente, restauramos el cierre automático
    if (calendarClosed) {
      onUpdatePeriodConfig(
        periodConfig.copyWith(
          manualCloseOverride: null,
          closedAt: DateTime.now(),
        ),
      );
      return;
    }

    // El mes todavía NO ha llegado a su día 28/29/30/31: pedir confirmación antes de forzar cierre anticipado
    final remaining = SeniatFormat.daysRemainingToClose(selectedPeriod);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('El mes $selectedPeriod cierra el día $totalDays'),
        content: Text(
          'Este período tiene $totalDays días y cierra automáticamente el $closeStr a las 23:59 '
          '${remaining > 0 ? "(faltan $remaining días)" : "(cierra hoy a medianoche)"}.\n\n'
          '¿Deseas bloquearlo anticipadamente para simular el cierre desde ya?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Esperar al día $totalDays'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar Anticipadamente'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      onUpdatePeriodConfig(
        periodConfig.copyWith(
          manualCloseOverride: true,
          closedAt: DateTime.now(),
        ),
      );
    }
  }

  void _copyToClipboard(BuildContext context, String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copiado para $label: $value'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _editPeriodValuesDialog(BuildContext context) async {
    final c20 = TextEditingController(
      text: SeniatFormat.portalInput(periodConfig.previousMonthCredit),
    );
    final c42 = TextEditingController(
      text: SeniatFormat.portalInput(periodConfig.salesTaxable16),
    );
    final c40 = TextEditingController(
      text: SeniatFormat.portalInput(periodConfig.salesExempt),
    );
    final cRet = TextEditingController(
      text: SeniatFormat.portalInput(periodConfig.withholdings),
    );

    final updated = await showDialog<PeriodConfig>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Datos Complementarios ($selectedPeriod)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: c20,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Casilla 20: Excedente Crédito Mes Anterior',
                  helperText: 'Ítem 60 de la declaración anterior (ej: 983,49)',
                  suffixText: 'Bs.',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Ventas del Mes (Opcional, para calcular IVA a pagar):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: c42,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Casilla 42: Ventas Gravadas (Base 16%)',
                  suffixText: 'Bs.',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: c40,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Casilla 40: Ventas Exentas (activa Prorrata)',
                  suffixText: 'Bs.',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: cRet,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Retenciones de IVA a descontar',
                  suffixText: 'Bs.',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(
                ctx,
                periodConfig.copyWith(
                  previousMonthCredit: SeniatFormat.parseAmount(c20.text),
                  salesTaxable16: SeniatFormat.parseAmount(c42.text),
                  salesExempt: SeniatFormat.parseAmount(c40.text),
                  withholdings: SeniatFormat.parseAmount(cRet.text),
                ),
              );
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );

    if (updated != null) {
      onUpdatePeriodConfig(updated);
    }
  }

  void _copyFullReport(BuildContext context) {
    final buffer = StringBuffer()
      ..writeln('RESUMEN DECLARACIÓN IVA SENIAT (FORMA 30)')
      ..writeln('Período de Imposición: $selectedPeriod')
      ..writeln(
        'Estado: ${periodConfig.isClosed ? "MES CERRADO" : "EN CURSO"}',
      )
      ..writeln('Facturas incluidas: ${summary.includedInvoicesCount}')
      ..writeln('-----------------------------------------')
      ..writeln(
        'Casilla 30 (Exento / Sin derecho): ${SeniatFormat.portalInput(summary.casilla30)}',
      )
      ..writeln(
        'Casilla 33 (Base Imponible 16%):   ${SeniatFormat.portalInput(summary.casilla33)}',
      )
      ..writeln(
        'Casilla 34 (Crédito Fiscal 16%):   ${SeniatFormat.bs(summary.casilla34)}',
      )
      ..writeln(
        'Casilla 35 (Total Compras Mes):    ${SeniatFormat.bs(summary.casilla35)}',
      )
      ..writeln(
        'Casilla 70 (Totalmente Deducible): ${SeniatFormat.portalInput(summary.casilla70)}',
      )
      ..writeln(
        'Casilla 20 (Excedente Anterior):   ${SeniatFormat.bs(summary.casilla20)}',
      )
      ..writeln(
        'Casilla 39 (TOTAL CRÉDITOS):       ${SeniatFormat.bs(summary.casilla39)}',
      );

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Resumen completo copiado al portapapeles'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isClosed = periodConfig.isClosed;
    final calendarClosed = periodConfig.isClosedByCalendar();
    final totalDays = periodConfig.daysInMonth;
    final closeDt = periodConfig.closingDate;
    final closeStr =
        '${closeDt.day.toString().padLeft(2, '0')}/${closeDt.month.toString().padLeft(2, '0')}/${closeDt.year}';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
      children: [
        // Encabezado de Cierre de Mes con detección automática de 28 / 29 / 30 / 31 días
        Card(
          elevation: 0,
          color: isClosed
              ? Colors.green.shade50
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isClosed ? Colors.green.shade400 : Colors.grey.shade300,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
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
                                    'Período: $p (${SeniatFormat.daysInPeriod(p)} días)',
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
                      tooltip: 'Ver Libro de Compras',
                      onPressed: onOpenPurchaseBook,
                      icon: const Icon(Icons.menu_book_outlined),
                    ),
                    IconButton(
                      tooltip: 'Copiar resumen completo',
                      onPressed: () => _copyFullReport(context),
                      icon: const Icon(Icons.share_outlined),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onOpenPurchaseBook,
                    icon: const Icon(Icons.menu_book_outlined, size: 18),
                    label: Text(
                      'Ver Libro de Compras (${periodInvoices.length})',
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(top: 4, bottom: 14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isClosed
                        ? Colors.green.shade700
                        : Colors.blueGrey.shade800,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isClosed ? Icons.verified : Icons.event_available,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              periodConfig.statusBannerText(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Corte detectado: ${SeniatFormat.periodRangeDescription(selectedPeriod)}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: isClosed
                            ? Colors.orange.shade800
                            : Colors.green.shade700,
                      ),
                      onPressed: () => _handleCloseToggle(context),
                      icon: Icon(isClosed ? Icons.lock_open : Icons.lock),
                      label: Text(
                        isClosed
                            ? (calendarClosed
                                ? 'Reabrir Temporalmente'
                                : 'Volver a Cierre Automático (día $totalDays)')
                            : (calendarClosed
                                ? 'Restaurar Mes Cerrado (día $totalDays)'
                                : 'Simular Cierre Anticipado'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => _editPeriodValuesDialog(context),
                      icon: const Icon(Icons.tune, size: 18),
                      label: const Text('Casilla 20 / Ventas'),
                    ),
                  ],
                ),
                if (!calendarClosed) ...[
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.schedule,
                        size: 18,
                        color: Colors.amber.shade900,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Este mes tiene $totalDays días y pasará a MES CERRADO automáticamente al finalizar el $closeStr. Pulsa "Registrar" en el portal SENIAT recién después del $closeStr.',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),

        // Tarjeta de Copiado Rápido en Formato SENIAT (sin puntos, con coma)
        Card(
          elevation: 1,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.content_paste_go,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Montos Exactos para Pegar en SENIAT',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Ya formateados sin puntos de mil y con coma decimal, tal como exige el portal:',
                  style: TextStyle(fontSize: 13, height: 1.35, color: Colors.black54),
                ),
                const SizedBox(height: 16),
                _CopyablePortalField(
                  stepBadge: 'PASO 1',
                  title: 'Casilla 30 (Compras no gravadas / Exentas)',
                  instruction: 'Escribir directo en el recuadro blanco 30',
                  portalValue: SeniatFormat.portalInput(summary.casilla30),
                  onCopy: () => _copyToClipboard(
                    context,
                    SeniatFormat.portalInput(summary.casilla30),
                    'Casilla 30',
                  ),
                ),
                const SizedBox(height: 12),
                _CopyablePortalField(
                  stepBadge: 'PASO 2',
                  title: 'Casilla 33 (Base Imponible Alícuota General 16%)',
                  instruction:
                      'Clic en recuadro 33 → Elegir 16% → Pegar monto → Agregar → Cerrar',
                  portalValue: SeniatFormat.portalInput(summary.casilla33),
                  onCopy: () => _copyToClipboard(
                    context,
                    SeniatFormat.portalInput(summary.casilla33),
                    'Casilla 33',
                  ),
                ),
                const SizedBox(height: 12),
                if (!summary.appliesProrrata)
                  _CopyablePortalField(
                    stepBadge: 'PASO 3',
                    title: 'Casilla 70 (Créditos Fiscales Totalmente Deducibles)',
                    instruction:
                        'Si queda en blanco al cerrar la 33, pega este monto',
                    portalValue: SeniatFormat.portalInput(summary.casilla70),
                    onCopy: () => _copyToClipboard(
                      context,
                      SeniatFormat.portalInput(summary.casilla70),
                      'Casilla 70',
                    ),
                  )
                else
                  _CopyablePortalField(
                    stepBadge: 'PASO 3 (PRORRATA ${summary.prorrataPercentage}%)',
                    title: 'Casilla 37 (Créditos Fiscales por Prorrata)',
                    instruction:
                        'Por tener ventas exentas, aplica factor de prorrata en Casilla 37',
                    portalValue: SeniatFormat.portalInput(summary.casilla37),
                    onCopy: () => _copyToClipboard(
                      context,
                      SeniatFormat.portalInput(summary.casilla37),
                      'Casilla 37',
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        // Réplica Visual Exacta de la Pantalla del Portal SENIAT (Filas 10 a 26)
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade500, width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black12,
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                color: const Color(0xFFF3F3F3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'VISTA PREVIA PORTAL SENIAT',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Período de Imposición: $selectedPeriod',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.grey),
              // Cabecera gris oficial de la tabla
              Container(
                color: const Color(0xFFD9D9D9),
                padding:
                    const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                child: const Row(
                  children: [
                    SizedBox(width: 26),
                    Expanded(
                      flex: 5,
                      child: Text(
                        'CRÉDITOS FISCALES',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        'BASE IMPONIBLE (Bs.)',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: Text(
                        'CRÉDITO FISCAL (Bs.)',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              _SeniatDualRow(
                rowNum: '10',
                label: 'Compras no Gravadas y/o sin Derecho a Crédito Fiscal',
                baseCode: '30',
                baseEditable: true,
                baseValue: summary.casilla30 > 0
                    ? SeniatFormat.portalInput(summary.casilla30)
                    : '',
                baseHighlight: summary.casilla30 > 0,
                creditCode: null,
                creditValue: null,
              ),
              const _SeniatDualRow(
                rowNum: '11',
                label: 'Importación Gravadas por Alícuota General',
                baseCode: '31',
                baseEditable: true,
                baseValue: '',
                creditCode: '32',
                creditValue: '',
              ),
              const _SeniatDualRow(
                rowNum: '12',
                label:
                    'Importaciones Gravadas por Alicuota General más Alícuota Adicional',
                baseCode: '312',
                baseEditable: true,
                baseValue: '',
                creditCode: '322',
                creditValue: '',
              ),
              const _SeniatDualRow(
                rowNum: '13',
                label: 'Importaciones Gravadas por Alicuota Reducida',
                baseCode: '313',
                baseEditable: true,
                baseValue: '',
                creditCode: '323',
                creditValue: '',
              ),
              _SeniatDualRow(
                rowNum: '14',
                label: 'Compras Internas Gravadas por Alícuota General',
                baseCode: '33',
                baseEditable: true,
                baseValue: summary.casilla33 > 0
                    ? SeniatFormat.portalInput(summary.casilla33)
                    : '',
                baseHighlight: summary.casilla33 > 0,
                creditCode: '34',
                creditValue: summary.casilla34 > 0
                    ? SeniatFormat.bs(summary.casilla34)
                    : '',
              ),
              _SeniatDualRow(
                rowNum: '15',
                label:
                    'Compras Internas Gravadas por Alícuota General más Alícuota Adicional',
                baseCode: '332',
                baseEditable: true,
                baseValue: summary.casilla332 > 0
                    ? SeniatFormat.portalInput(summary.casilla332)
                    : '',
                baseHighlight: summary.casilla332 > 0,
                creditCode: '342',
                creditValue: summary.casilla342 > 0
                    ? SeniatFormat.bs(summary.casilla342)
                    : '',
              ),
              _SeniatDualRow(
                rowNum: '16',
                label: 'Compras Internas Gravadas por Alícuota Reducida',
                baseCode: '333',
                baseEditable: true,
                baseValue: summary.casilla333 > 0
                    ? SeniatFormat.portalInput(summary.casilla333)
                    : '',
                baseHighlight: summary.casilla333 > 0,
                creditCode: '343',
                creditValue: summary.casilla343 > 0
                    ? SeniatFormat.bs(summary.casilla343)
                    : '',
              ),
              _SeniatDualRow(
                rowNum: '17',
                label: 'Total Compras y Créditos Fiscales del Período',
                baseCode: '35',
                baseEditable: false,
                baseValue: SeniatFormat.bs(summary.casilla35),
                creditCode: '36',
                creditValue: SeniatFormat.bs(summary.casilla36),
              ),
              _SeniatSingleRow(
                rowNum: '18',
                label: 'Créditos Fiscales Totalmente Deducibles',
                code: '70',
                editable: true,
                highlight: summary.casilla70 > 0,
                value: summary.casilla70 > 0
                    ? SeniatFormat.portalInput(summary.casilla70)
                    : '',
              ),
              _SeniatSingleRow(
                rowNum: '19',
                label:
                    'Créditos Fiscales producto de la Aplicación del porcentaje de la prorrata',
                code: '37',
                editable: true,
                highlight: summary.casilla37 > 0,
                value: summary.casilla37 > 0
                    ? SeniatFormat.portalInput(summary.casilla37)
                    : '',
              ),
              _SeniatSingleRow(
                rowNum: '20',
                label:
                    'Total créditos fiscales deducibles... Realice la operación (70 + 37)',
                code: '71',
                editable: false,
                value: SeniatFormat.bs(summary.casilla71),
              ),
              _SeniatSingleRow(
                rowNum: '21',
                label:
                    'Excedente Créditos Fiscales del mes Anterior (ítem 60 de la declaración anterior)',
                code: '20',
                editable: false,
                value: SeniatFormat.bs(summary.casilla20),
              ),
              const _SeniatSingleRow(
                rowNum: '22',
                label: 'Reintegro Solicitado (sólo Exportadores)',
                code: '21',
                editable: true,
                value: '',
              ),
              const _SeniatSingleRow(
                rowNum: '23',
                label:
                    'Reintegro Solicitado (sólo quien suministre bienes o presten servicios a entes exonerados)',
                code: '81',
                editable: true,
                value: '',
              ),
              const _SeniatSingleRow(
                rowNum: '24',
                label: 'Ajustes a los Créditos Fiscales de períodos anteriores',
                code: '38',
                editable: true,
                value: '',
              ),
              const _SeniatSingleRow(
                rowNum: '25',
                label:
                    'Certificados de Débitos Fiscales Exonerados (emitidos por entes exonerados). Registrado en el período',
                code: '82',
                editable: true,
                value: '',
              ),
              _SeniatSingleRow(
                rowNum: '26',
                label: 'Total Créditos Fiscales',
                code: '39',
                editable: false,
                isTotalBold: true,
                value: SeniatFormat.bs(summary.casilla39),
              ),

              Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                color: const Color(0xFFF9F9F9),
                alignment: Alignment.center,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 5),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.grey.shade300],
                    ),
                    border: Border.all(color: Colors.grey.shade600),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'Guardar',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.black87,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Diferencia de redondeo de 0,01 Bs. (explicada en el video de YouTube)
        if (summary.portalRoundingDiff.abs() > 0.001) ...[
          const SizedBox(height: 16),
          Card(
            color: Colors.blue.shade50,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Nota de redondeo SENIAT: La suma del IVA impreso en tus tickets es ${SeniatFormat.bs(summary.sumPrintedVatOnReceipts)} Bs., y el cálculo automático del portal (Base × 16%) da ${SeniatFormat.bs(summary.casilla36)} Bs. (diferencia normal de ${SeniatFormat.bs(summary.portalRoundingDiff)} Bs.).',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Colors.blue.shade900,
                ),
              ),
            ),
          ),
        ],

        // Vista previa de Autoliquidación si cargó Ventas o Excedente
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Proyección de Autoliquidación (Paso Siguiente)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
                ),
                const SizedBox(height: 14),
                _AutoliqRow(
                  label: 'Débito Fiscal por Ventas 16% (Casilla 43)',
                  value: '${SeniatFormat.bs(summary.debitoFiscal43)} Bs.',
                ),
                _AutoliqRow(
                  label: 'Menos: Total Créditos Fiscales (Casilla 39)',
                  value: '- ${SeniatFormat.bs(summary.casilla39)} Bs.',
                ),
                if (periodConfig.withholdings > 0)
                  _AutoliqRow(
                    label: 'Menos: Retenciones de IVA',
                    value: '- ${SeniatFormat.bs(periodConfig.withholdings)} Bs.',
                  ),
                const Divider(height: 24),
                if (summary.impuestoAPagar90 > 0)
                  _AutoliqRow(
                    label: 'Total IVA a Pagar (Casilla 90)',
                    value: '${SeniatFormat.bs(summary.impuestoAPagar90)} Bs.',
                    bold: true,
                    color: Colors.red.shade800,
                  )
                else
                  _AutoliqRow(
                    label: 'Excedente de Crédito Fiscal para el Próximo Mes (Ítem 60)',
                    value:
                        '${SeniatFormat.bs(summary.excedenteProximoMes60)} Bs.',
                    bold: true,
                    color: Colors.green.shade800,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CopyablePortalField extends StatelessWidget {
  final String stepBadge;
  final String title;
  final String instruction;
  final String portalValue;
  final VoidCallback onCopy;

  const _CopyablePortalField({
    required this.stepBadge,
    required this.title,
    required this.instruction,
    required this.portalValue,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              stepBadge,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            instruction,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  portalValue,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: onCopy,
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copiar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SeniatDualRow extends StatelessWidget {
  final String rowNum;
  final String label;
  final String baseCode;
  final bool baseEditable;
  final String baseValue;
  final bool baseHighlight;
  final String? creditCode;
  final String? creditValue;

  const _SeniatDualRow({
    required this.rowNum,
    required this.label,
    required this.baseCode,
    required this.baseEditable,
    required this.baseValue,
    this.baseHighlight = false,
    required this.creditCode,
    required this.creditValue,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.shade300)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 24,
            child: Text(
              rowNum,
              style: const TextStyle(fontSize: 11, color: Colors.black87),
            ),
          ),
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  color: Colors.black87,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: _SeniatCellBox(
              code: baseCode,
              editable: baseEditable,
              highlight: baseHighlight,
              value: baseValue,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: creditCode == null
                ? Container(height: 30, color: const Color(0xFFE0E0E0))
                : _SeniatCellBox(
                    code: creditCode!,
                    editable: false,
                    value: creditValue ?? '',
                  ),
          ),
        ],
      ),
    );
  }
}

class _SeniatSingleRow extends StatelessWidget {
  final String rowNum;
  final String label;
  final String code;
  final bool editable;
  final bool highlight;
  final bool isTotalBold;
  final String value;

  const _SeniatSingleRow({
    required this.rowNum,
    required this.label,
    required this.code,
    required this.editable,
    this.highlight = false,
    this.isTotalBold = false,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.shade300)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 24,
            child: Text(
              rowNum,
              style: const TextStyle(fontSize: 11, color: Colors.black87),
            ),
          ),
          Expanded(
            flex: 8,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  color: Colors.black,
                  fontWeight:
                      isTotalBold ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: _SeniatCellBox(
              code: code,
              editable: editable,
              highlight: highlight,
              isBold: isTotalBold,
              value: value,
            ),
          ),
        ],
      ),
    );
  }
}

class _SeniatCellBox extends StatelessWidget {
  final String code;
  final bool editable;
  final bool highlight;
  final bool isBold;
  final String value;

  const _SeniatCellBox({
    required this.code,
    required this.editable,
    this.highlight = false,
    this.isBold = false,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 23,
          child: Text(
            code,
            style: TextStyle(
              fontSize: 10,
              color: Colors.black87,
              decoration: editable ? TextDecoration.underline : null,
            ),
          ),
        ),
        Expanded(
          child: Container(
            height: 30,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: editable
                  ? (highlight ? const Color(0xFFE8F5E9) : Colors.white)
                  : const Color(0xFFF1F1F1),
              border: Border.all(
                color: highlight
                    ? Colors.green.shade700
                    : (editable ? Colors.black54 : Colors.grey.shade400),
                width: highlight ? 1.4 : 0.9,
              ),
            ),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.black,
                fontFamily: 'monospace',
                fontWeight:
                    (highlight || isBold) ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AutoliqRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  const _AutoliqRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
