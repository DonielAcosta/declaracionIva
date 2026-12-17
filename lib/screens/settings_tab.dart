import 'package:flutter/material.dart';

import '../models/tax_models.dart';

class SettingsTab extends StatefulWidget {
  final TaxpayerProfile profile;
  final ValueChanged<TaxpayerProfile> onSaveProfile;
  final VoidCallback onRestoreDemoData;
  final VoidCallback onClearAllInvoices;

  const SettingsTab({
    super.key,
    required this.profile,
    required this.onSaveProfile,
    required this.onRestoreDemoData,
    required this.onClearAllInvoices,
  });

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _rifCtrl;
  late final TextEditingController _apiKeyCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.profile.fullName);
    _rifCtrl = TextEditingController(text: widget.profile.rifOrCedula);
    _apiKeyCtrl = TextEditingController(text: widget.profile.geminiApiKey);
  }

  @override
  void didUpdateWidget(covariant SettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.fullName != widget.profile.fullName) {
      _nameCtrl.text = widget.profile.fullName;
    }
    if (oldWidget.profile.rifOrCedula != widget.profile.rifOrCedula) {
      _rifCtrl.text = widget.profile.rifOrCedula;
    }
    if (oldWidget.profile.geminiApiKey != widget.profile.geminiApiKey) {
      _apiKeyCtrl.text = widget.profile.geminiApiKey;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _rifCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  void _save() {
    widget.onSaveProfile(
      widget.profile.copyWith(
        fullName: _nameCtrl.text.trim(),
        rifOrCedula: _rifCtrl.text.trim(),
        geminiApiKey: _apiKeyCtrl.text.trim(),
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Datos del contribuyente guardados')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Contribuyente (Validación de Facturas)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16.5),
                ),
                const SizedBox(height: 8),
                const Text(
                  'La app compara automáticamente este RIF/Cédula contra cada factura fotografiada para excluir facturas que salgan a nombre de otra persona.',
                  style: TextStyle(fontSize: 13, height: 1.4, color: Colors.black54),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nombre o Razón Social',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _rifCtrl,
                  decoration: const InputDecoration(
                    labelText: 'RIF o Cédula (ej: V-25237858-0)',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  'Lectura IA Avanzada Opcional (Gemini Vision)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 8),
                const Text(
                  'En Android/iOS el reconocimiento OCR funciona gratis y sin internet con ML Kit. Si además agregas una API Key de Gemini, también leerá fotos rotadas o borrosas en PC y móvil.',
                  style: TextStyle(fontSize: 13, height: 1.4, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _apiKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Gemini API Key (opcional)',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.key),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save),
                    label: const Text('Guardar Configuración'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Gestión de Datos Locales',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore),
                  title: const Text('Restaurar facturas cargadas de 12/2026'),
                  subtitle: const Text(
                    'Carga las 5 facturas de diciembre 2026 + excedente de 983,49 Bs.',
                  ),
                  onTap: widget.onRestoreDemoData,
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.delete_sweep_outlined,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Vaciar todas las facturas',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  subtitle: const Text('Deja el historial limpio desde cero'),
                  onTap: widget.onClearAllInvoices,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
