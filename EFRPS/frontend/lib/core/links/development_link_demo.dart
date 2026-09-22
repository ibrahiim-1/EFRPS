import 'package:flutter/widgets.dart';

import 'demo_link_accounts.dart';
import 'link_service.dart';
import 'mock_link_service.dart';

/// Owns one [MockLinkService] for development role previews.
///
/// Place above both Patient and Caretaker preview routes so returning to Login
/// and switching roles reuses the same in-memory state. Restarting the app
/// creates a fresh service and resets demo link state.
///
/// Mounted only from [EfrpsApp] in debug mode — release builds do not seed or
/// expose mock account state. This is not authentication, persistence, or a
/// mutable global singleton.
class DevelopmentLinkDemoHost extends StatefulWidget {
  const DevelopmentLinkDemoHost({super.key, required this.child});

  final Widget child;

  @override
  State<DevelopmentLinkDemoHost> createState() =>
      _DevelopmentLinkDemoHostState();
}

class _DevelopmentLinkDemoHostState extends State<DevelopmentLinkDemoHost> {
  late final MockLinkService _linkService;

  @override
  void initState() {
    super.initState();
    _linkService = MockLinkService(
      knownPatientIds: [kDemoLinkPatient.id],
      knownCaretakerIds: [
        for (final account in kDemoLinkCaretakers) account.id,
      ],
    );
  }

  @override
  void dispose() {
    _linkService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DevelopmentLinkDemo(
      linkService: _linkService,
      patient: kDemoLinkPatient,
      caretakerDirectory: kDemoLinkCaretakers,
      previewCaretaker: kDemoPreviewCaretaker,
      child: widget.child,
    );
  }
}

/// Provides the shared development [LinkService] and demo account identities.
///
/// Dependents rebuild when the service notifies listeners.
class DevelopmentLinkDemo extends InheritedNotifier<LinkService> {
  const DevelopmentLinkDemo({
    super.key,
    required LinkService linkService,
    required this.patient,
    required this.caretakerDirectory,
    required this.previewCaretaker,
    required super.child,
  }) : super(notifier: linkService);

  /// Fictional patient for the Patient development preview.
  final DemoLinkAccount patient;

  /// Registered caretaker accounts available for patient search/selection.
  final List<DemoLinkAccount> caretakerDirectory;

  /// Caretaker identity represented by the Caretaker development preview.
  final DemoLinkAccount previewCaretaker;

  LinkService get linkService => notifier!;

  static DevelopmentLinkDemo of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DevelopmentLinkDemo>();
    assert(
      scope != null,
      'DevelopmentLinkDemo.of() called outside DevelopmentLinkDemoHost.',
    );
    return scope!;
  }

  static DevelopmentLinkDemo? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<DevelopmentLinkDemo>();
  }

  DemoLinkAccount? caretakerById(String id) {
    for (final account in caretakerDirectory) {
      if (account.id == id) {
        return account;
      }
    }
    return null;
  }

  @override
  bool updateShouldNotify(DevelopmentLinkDemo oldWidget) {
    return linkService != oldWidget.linkService ||
        patient != oldWidget.patient ||
        previewCaretaker != oldWidget.previewCaretaker ||
        caretakerDirectory != oldWidget.caretakerDirectory;
  }
}
