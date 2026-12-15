import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../domain/models/app_invite_config.dart';

/// The shareable poster. Exported at 3x via RepaintBoundary, featuring
/// SecureCalc highlights and dual QR codes for both Android and iOS.
class InviteFeatureCard extends StatelessWidget {
  final InviteCardTheme theme;

  const InviteFeatureCard({
    super.key,
    this.theme = AppInviteConfig.defaultTheme,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          colors: theme.gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.gradient.first.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            // Single soft glow. The only decoration.
            Positioned(
              top: -60,
              right: -50,
              child: Container(
                width: 190,
                height: 190,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.accentColor.withValues(alpha: 0.16),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Brand + platform pill
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/icons/app_icon.png',
                          width: 42,
                          height: 42,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          AppInviteConfig.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 0.7,
                          ),
                        ),
                        child: const Text(
                          'iOS & Android',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 22),

                  // Headline: the main message
                  const Text(
                    'Privacy hidden\nin plain sight.',
                    style: TextStyle(
                      fontSize: 30,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.0,
                      color: Colors.white,
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Features sit directly on the gradient (no inner box)
                  for (int i = 0;
                      i < AppInviteConfig.posterFeatures.length;
                      i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _PosterFeatureRow(
                      feature: AppInviteConfig.posterFeatures[i],
                    ),
                  ],

                  const SizedBox(height: 22),

                  // Dual QR Download Block (Android + iOS)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Scan to download',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                            Text(
                              'Pick your device',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: theme.gradient.first,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final tileWidth =
                                ((constraints.maxWidth - 10) / 2).clamp(90.0, 180.0);
                            final qrSize = (tileWidth - 28).clamp(72.0, 108.0);
                            return Row(
                              children: [
                                Expanded(
                                  child: _PlatformQrTile(
                                    url: AppInviteConfig.androidPlayStoreUrl,
                                    qrSize: qrSize,
                                    platformLabel: 'Android',
                                    storeLabel: 'Google Play',
                                    icon: Icons.android_rounded,
                                    accentColor: const Color(0xFF0F9D58),
                                    eyeColor: theme.gradient.first,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _PlatformQrTile(
                                    url: AppInviteConfig.iosTestFlightUrl,
                                    qrSize: qrSize,
                                    platformLabel: 'iOS',
                                    storeLabel: 'TestFlight Beta',
                                    icon: Icons.apple_rounded,
                                    accentColor: const Color(0xFF0F172A),
                                    eyeColor: theme.gradient.first,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlatformQrTile extends StatelessWidget {
  final String url;
  final double qrSize;
  final String platformLabel;
  final String storeLabel;
  final IconData icon;
  final Color accentColor;
  final Color eyeColor;

  const _PlatformQrTile({
    required this.url,
    required this.qrSize,
    required this.platformLabel,
    required this.storeLabel,
    required this.icon,
    required this.accentColor,
    required this.eyeColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFE2E8F0),
          width: 0.9,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: QrImageView(
              data: url,
              version: QrVersions.auto,
              size: qrSize,
              padding: EdgeInsets.zero,
              backgroundColor: Colors.white,
              eyeStyle: QrEyeStyle(
                eyeShape: QrEyeShape.circle,
                color: eyeColor,
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.circle,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: accentColor),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  platformLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 1),
          Text(
            storeLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _PosterFeatureRow extends StatelessWidget {
  final InvitePosterFeature feature;

  const _PosterFeatureRow({required this.feature});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(feature.icon, size: 17, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            feature.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ],
    );
  }
}
