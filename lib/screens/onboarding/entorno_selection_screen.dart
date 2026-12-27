import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:krezium/providers/entorno_provider.dart';

import '../../main.dart' show RootScaffold;

class EntornoSelectionScreen extends ConsumerStatefulWidget {
  const EntornoSelectionScreen({super.key});

  @override
  ConsumerState<EntornoSelectionScreen> createState() => _EntornoSelectionScreenState();
}

class _EntornoSelectionScreenState extends ConsumerState<EntornoSelectionScreen> {
  Entorno? _selected;
  bool _saving = false;

  void _select(Entorno entorno) {
    if (_saving) return;
    setState(() => _selected = entorno);
  }

  Future<void> _continue() async {
    final selected = _selected;
    if (selected == null || _saving) return;

    setState(() => _saving = true);
    ref.read(entornoProvider.notifier).state = selected;
    await savePreferredEntorno(selected);
    if (!mounted) return;

    // This screen owns the navigation. It must not reuse the WelcomeScreen's
    // BuildContext after that route has been replaced.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const RootScaffold()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selected;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 32),
              Text(
                '¿Por dónde empezamos?',
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Elige la vista que quieres ver al abrir Krezium. Puedes cambiarla desde Cuenta en cualquier momento.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 32),
              _EntornoCard(
                icono: Icons.credit_card,
                titulo: 'Créditos',
                descripcion: 'Gestiona tus tarjetas, cupos de tienda y préstamos.',
                selected: selected == Entorno.creditos,
                onTap: () => _select(Entorno.creditos),
              ),
              const SizedBox(height: 16),
              _EntornoCard(
                icono: Icons.account_balance_wallet,
                titulo: 'Finanzas',
                descripcion: 'Registra tus gastos e ingresos del día a día.',
                selected: selected == Entorno.finanzas,
                onTap: () => _select(Entorno.finanzas),
              ),
              const Spacer(),
              FilledButton(
                onPressed: selected == null || _saving ? null : _continue,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Continuar'),
              ),
              const SizedBox(height: 8),
              Text(
                selected == null
                    ? 'Selecciona una opción para continuar'
                    : 'Puedes cambiar esta vista después desde Cuenta',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntornoCard extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String descripcion;
  final bool selected;
  final VoidCallback onTap;

  const _EntornoCard({
    required this.icono,
    required this.titulo,
    required this.descripcion,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: selected ? primary.withValues(alpha: 0.08) : null,
          border: Border.all(
            color: selected
                ? primary
                : theme.colorScheme.outline.withValues(alpha: 0.3),
            width: selected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(icono, size: 40, color: primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(descripcion, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle : Icons.chevron_right,
              color: selected ? primary : theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
