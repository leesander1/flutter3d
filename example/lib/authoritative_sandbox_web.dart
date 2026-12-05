/// Authoritative-server runner stub (web / non-io targets).
///
/// The authoritative server is a `dart:io` `HttpServer` + `WebSocket`, so it
/// can't run on web. This stub renders a screen explaining that the
/// authoritative path is native-only; on web, client-side prediction +
/// rollback (`prediction.dart`) remains the deterministic fallback.
library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter3d_engine/flutter3d.dart' as f3d;

/// A stub screen shown on web / non-io targets where no authoritative server
/// can run. Keeps the runner entry point consistent across platforms.
class AuthoritativeSandboxScreen extends StatelessWidget {
  const AuthoritativeSandboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1B2430),
      body: Center(
        child: f3d.UiLayer(
          root: f3d.UiPanel(
            color: const Color(0xCC223344),
            padding: const EdgeInsets.all(12),
            children: <f3d.UiNode>[
              f3d.UiText('flutter3d · authoritative server runner'),
              f3d.UiText('The authoritative server is native-only (dart:io).'),
              f3d.UiText('On web, client-side prediction + rollback is the '
                  'deterministic fallback.'),
            ],
          ),
        ),
      ),
    );
  }
}
