import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/push/emergency_alert_push_controller.dart';
import '../../../core/push/emergency_alert_push_state.dart';
import '../../../core/push/push_notification_navigation.dart';
import '../../../core/push/push_notification_payload.dart';
import '../../../core/session/app_session_scope.dart';
import '../../../core/theme/app_theme.dart';

/// Listens for foreground banners and authorized notification opens.
///
/// Does not register devices or request permission by itself.
class EmergencyAlertPushHost extends StatefulWidget {
  const EmergencyAlertPushHost({super.key, required this.child});

  final Widget child;

  @override
  State<EmergencyAlertPushHost> createState() => _EmergencyAlertPushHostState();
}

class _EmergencyAlertPushHostState extends State<EmergencyAlertPushHost> {
  EmergencyAlertPushController? _push;
  PushNotificationNavigator? _navigator;
  String? _openingDedupeKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppSessionScope.of(context);
    final push = scope.emergencyAlertPushController;
    if (!identical(_push, push)) {
      _push?.removeListener(_onPushChanged);
      _push = push;
      _push?.addListener(_onPushChanged);
      if (push != null && scope.emergencyAlertService != null) {
        _navigator = PushNotificationNavigator(
          accountSession: scope.accountSession,
          recordsAccess: scope.recordsAccess,
          alertService: scope.emergencyAlertService!,
          pushController: push,
          navigatorKey: scope.rootNavigatorKey,
        );
        unawaited(push.consumeInitialMessageIfAny());
      } else {
        _navigator = null;
      }
    }
    _onPushChanged();
  }

  @override
  void dispose() {
    _push?.removeListener(_onPushChanged);
    super.dispose();
  }

  void _onPushChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    final pending = _push?.state.pendingNavigation;
    if (pending != null) {
      unawaited(_open(pending));
    }
  }

  Future<void> _open(EmergencyAlertPushPayload payload) async {
    if (_openingDedupeKey == payload.dedupeKey) {
      return;
    }
    final nav = _navigator;
    if (nav == null) {
      return;
    }
    _openingDedupeKey = payload.dedupeKey;
    try {
      await nav.openAuthorized(payload);
    } finally {
      if (_openingDedupeKey == payload.dedupeKey) {
        _openingDedupeKey = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final push = _push;
    final banner = push?.state.foregroundBanner;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (banner != null && push != null)
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + 8,
            child: Material(
              elevation: 2,
              color: AppColors.navy,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Emergency alert — open to review',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        unawaited(_open(banner));
                      },
                      child: const Text(
                        'Open',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    IconButton(
                      onPressed: push.dismissForegroundBanner,
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (push?.state.phase == EmergencyAlertPushPhase.backendUnavailable)
          const SizedBox.shrink(),
      ],
    );
  }
}
