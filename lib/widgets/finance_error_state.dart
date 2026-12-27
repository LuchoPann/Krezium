import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Consistent, user-facing failure state for the Finanzas module.
/// Technical exception details stay in logs instead of leaking into the UI.
class FinanceErrorState extends StatelessWidget {
  final VoidCallback onRetry;

  const FinanceErrorState({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppThemeColors>()!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: AppIconSize.large, color: colors.textTertiary),
            const SizedBox(height: 16),
            Text(
              'No pudimos cargar esta información.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppTextSize.body, color: colors.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              'Tus datos siguen guardados localmente. Intenta nuevamente.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppTextSize.caption, color: colors.textTertiary),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: AppIconSize.small),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}
