import 'package:flutter/material.dart';

import '../app.dart';
import '../build_identity.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/backgrounds.dart';

/// Firebase identity diagnostics for the isolated physical-device test app.
/// The call site is compile-time guarded by [BuildIdentity.isIsolatedTestApp].
class TestFirebaseInfoCard extends StatelessWidget {
  const TestFirebaseInfoCard({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.syncOf(context);
    if (sync == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final user = sync.user;
        return GlassPanel(
          highlight: AppColors.turquoise,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('TEST UYGULAMASI — FIREBASE KİMLİĞİ', style: AppText.label),
              const SizedBox(height: 8),
              _line('Bundle ID', BuildIdentity.testBundleId),
              _line('Firebase project ID', sync.firebaseProjectId),
              _line('Firebase app name', sync.firebaseAppName),
              _line(
                'Anonymous Auth',
                user == null
                    ? 'Oturum yok'
                    : user.isAnonymous
                    ? 'Etkin (anonim)'
                    : 'Etkin (anonim değil)',
              ),
              _line('Auth UID', user?.uid),
              const SizedBox(height: 6),
              Text(
                'Bu alan yalnızca Ball Sort Party Test uygulamasında görünür. '
                'Token, API anahtarı ve diğer gizli bilgiler gösterilmez.',
                style: AppText.body.copyWith(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _line(String label, String? value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(label, style: AppText.body.copyWith(fontSize: 12)),
          ),
          Expanded(
            child: SelectableText(
              value == null || value.isEmpty ? 'Bekleniyor' : value,
              style: AppText.body.copyWith(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
