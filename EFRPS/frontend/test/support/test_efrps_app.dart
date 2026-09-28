import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:efrps_mobile/app.dart';
import 'package:efrps_mobile/core/accounts/account_session_controller.dart';
import 'package:efrps_mobile/core/auth/auth_session_controller.dart';

import 'fake_account_profile_service.dart';
import 'fake_auth_service.dart';

/// Builds an [EfrpsApp] with controllable auth/profile doubles.
class TestEfrpsHarness {
  TestEfrpsHarness({
    this.enableDevelopmentPreviews = true,
    FakeAuthService? auth,
    FakeAccountProfileService? profiles,
  }) : auth = auth ?? FakeAuthService(),
       profiles = profiles ?? FakeAccountProfileService() {
    authSession = AuthSessionController(authService: this.auth);
    accountSession = AccountSessionController(
      authSession: authSession,
      profileService: this.profiles,
    );
  }

  final bool enableDevelopmentPreviews;
  final FakeAuthService auth;
  final FakeAccountProfileService profiles;
  late final AuthSessionController authSession;
  late final AccountSessionController accountSession;

  Widget createApp() {
    return EfrpsApp(
      authSession: authSession,
      accountSession: accountSession,
      profileService: profiles,
      enableDevelopmentPreviews: enableDevelopmentPreviews,
    );
  }

  Future<void> dispose() async {
    accountSession.dispose();
    authSession.dispose();
    await profiles.dispose();
    await auth.dispose();
  }
}

Future<TestEfrpsHarness> pumpTestEfrpsApp(
  WidgetTester tester, {
  bool enableDevelopmentPreviews = true,
  FakeAuthService? auth,
  FakeAccountProfileService? profiles,
}) async {
  final harness = TestEfrpsHarness(
    enableDevelopmentPreviews: enableDevelopmentPreviews,
    auth: auth,
    profiles: profiles,
  );
  addTearDown(harness.dispose);
  await tester.pumpWidget(harness.createApp());
  // FakeAuthService emits the initial auth event on a microtask.
  await tester.pump();
  await tester.pump();
  return harness;
}
