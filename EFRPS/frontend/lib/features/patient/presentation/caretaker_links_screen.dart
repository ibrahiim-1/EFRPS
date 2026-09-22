import 'package:flutter/material.dart';

import '../../../core/links/demo_link_accounts.dart';
import '../../../core/links/development_link_demo.dart';
import '../../../core/links/link_models.dart';
import '../../../core/links/link_service.dart';
import '../../../core/theme/app_theme.dart';

/// Patient manage-caretaker-links screen (locked workflow direction).
///
/// Patient selects an existing caretaker account and sends a link request;
/// the caretaker later accepts or rejects. Figure 4.12(a) shows the reverse
/// direction visually — this screen keeps that styling but uses the locked
/// patient-initiated flow.
///
/// Driven by the shared development [LinkService], including unlink requests
/// while an active relationship remains visible until caretaker approval.
class CaretakerLinksScreen extends StatefulWidget {
  const CaretakerLinksScreen({super.key});

  @override
  State<CaretakerLinksScreen> createState() => _CaretakerLinksScreenState();
}

class _CaretakerLinksScreenState extends State<CaretakerLinksScreen> {
  final _searchController = TextEditingController();
  String? _selectedCaretakerId;
  String _query = '';
  bool _submitting = false;
  bool _submittingUnlink = false;
  String? _feedback;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<DemoLinkAccount> _filteredCaretakers(List<DemoLinkAccount> directory) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return directory;
    }
    return directory
        .where((account) {
          return account.displayName.toLowerCase().contains(q) ||
              account.email.toLowerCase().contains(q);
        })
        .toList(growable: false);
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onSearchChanged(String value, List<DemoLinkAccount> directory) {
    setState(() {
      _query = value;
      final stillVisible = _filteredCaretakers(
        directory,
      ).any((account) => account.id == _selectedCaretakerId);
      if (!stillVisible) {
        _selectedCaretakerId = null;
      }
    });
  }

  Future<void> _submit(DevelopmentLinkDemo demo) async {
    if (_submitting) {
      return;
    }
    if (_selectedCaretakerId == null) {
      _showMessage('Select a caretaker before sending a link request.');
      return;
    }

    setState(() {
      _submitting = true;
      _feedback = null;
    });

    try {
      demo.linkService.sendLinkRequest(
        actorPatientId: demo.patient.id,
        caretakerId: _selectedCaretakerId!,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _feedback = null;
        _selectedCaretakerId = null;
        _query = '';
        _searchController.clear();
      });
      _showMessage('Link request sent.');
    } on LinkServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _feedback = _patientFacingMessage(error);
      });
      _showMessage(_patientFacingMessage(error));
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  Future<void> _requestUnlink(DevelopmentLinkDemo demo) async {
    if (_submittingUnlink) {
      return;
    }

    setState(() {
      _submittingUnlink = true;
      _feedback = null;
    });

    try {
      demo.linkService.requestUnlink(actorPatientId: demo.patient.id);
      if (!mounted) {
        return;
      }
      _showMessage('Unlink request sent.');
    } on LinkServiceException catch (error) {
      if (!mounted) {
        return;
      }
      final message = _unlinkFacingMessage(error);
      setState(() {
        _feedback = message;
      });
      _showMessage(message);
    } finally {
      if (mounted) {
        setState(() {
          _submittingUnlink = false;
        });
      }
    }
  }

  String _patientFacingMessage(LinkServiceException error) {
    switch (error.code) {
      case LinkServiceErrorCode.patientAlreadyPendingOrLinked:
        return 'You already have a pending request or an active caretaker '
            'link. A replacement request is not available yet.';
      case LinkServiceErrorCode.unknownCaretaker:
        return 'That caretaker account is not available in this demo.';
      case LinkServiceErrorCode.unknownPatient:
        return 'This demo patient account is not registered.';
      default:
        return 'Could not send the link request. Please try again.';
    }
  }

  String _unlinkFacingMessage(LinkServiceException error) {
    switch (error.code) {
      case LinkServiceErrorCode.noActiveRelationship:
        return 'There is no active caretaker link to unlink.';
      case LinkServiceErrorCode.unknownPatient:
        return 'This demo patient account is not registered.';
      default:
        return 'Could not send the unlink request. Please try again.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final demo = DevelopmentLinkDemo.maybeOf(context);
    if (demo == null) {
      return Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('‹  Dashboard'),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Manage caretaker links',
                  style: TextStyle(
                    color: AppColors.navy,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'The shared link demo is available only in development '
                  'previews.',
                  style: TextStyle(color: AppColors.muted, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final service = demo.linkService;
    final pending = service.pendingLinkRequestForPatient(demo.patient.id);
    final active = service.activeRelationshipForPatient(demo.patient.id);
    final pendingUnlink = service.pendingUnlinkForPatient(demo.patient.id);
    final linkHistory = service.linkRequestHistoryForPatient(demo.patient.id);
    final unlinkHistory = service.unlinkRequestHistoryForPatient(
      demo.patient.id,
    );

    LinkRequest? latestRejectedLink;
    for (final request in linkHistory) {
      if (request.status == LinkRequestStatus.rejected) {
        latestRejectedLink = request;
        break;
      }
    }

    // Only surface a rejected unlink while the relationship is still active
    // and nothing newer is pending — never override pending unlink/active link.
    UnlinkRequest? latestRejectedUnlink;
    if (active != null && pendingUnlink == null) {
      for (final request in unlinkHistory) {
        if (request.status == UnlinkRequestStatus.rejected &&
            request.linkId == active.linkId) {
          latestRejectedUnlink = request;
          break;
        }
      }
    }

    UnlinkRequest? latestApprovedUnlink;
    if (active == null && pending == null) {
      for (final request in unlinkHistory) {
        if (request.status == UnlinkRequestStatus.approved) {
          latestApprovedUnlink = request;
          break;
        }
      }
    }

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 48,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppTheme.dashboardMaxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('‹  Dashboard'),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Manage caretaker links',
                          style: TextStyle(
                            color: AppColors.navy,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Choose a caretaker who already has an account, '
                          'then send a link request.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 17,
                            fontWeight: FontWeight.w400,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _PreviewBanner(patientName: demo.patient.displayName),
                        const SizedBox(height: 24),
                        if (active != null)
                          _ActiveLinkCard(
                            caretaker:
                                demo.caretakerById(active.caretakerId) ??
                                DemoLinkAccount(
                                  id: active.caretakerId,
                                  displayName: active.caretakerId,
                                  email: '',
                                ),
                            unlinkPending: pendingUnlink != null,
                            unlinkRejected: latestRejectedUnlink != null,
                            submittingUnlink: _submittingUnlink,
                            onRequestUnlink: pendingUnlink == null
                                ? () => _requestUnlink(demo)
                                : null,
                          )
                        else if (pending != null)
                          _PendingRequestCard(
                            caretaker:
                                demo.caretakerById(pending.caretakerId) ??
                                DemoLinkAccount(
                                  id: pending.caretakerId,
                                  displayName: pending.caretakerId,
                                  email: '',
                                ),
                          )
                        else ...[
                          if (latestApprovedUnlink != null) ...[
                            _LinkEndedNotice(
                              caretakerName:
                                  demo
                                      .caretakerById(
                                        latestApprovedUnlink.caretakerId,
                                      )
                                      ?.displayName ??
                                  latestApprovedUnlink.caretakerId,
                            ),
                            const SizedBox(height: 20),
                          ] else if (latestRejectedLink != null) ...[
                            _RejectedNotice(
                              caretakerName:
                                  demo
                                      .caretakerById(
                                        latestRejectedLink.caretakerId,
                                      )
                                      ?.displayName ??
                                  latestRejectedLink.caretakerId,
                            ),
                            const SizedBox(height: 20),
                          ],
                          if (_feedback != null) ...[
                            _InlineFeedback(message: _feedback!),
                            const SizedBox(height: 16),
                          ],
                          const Text(
                            'Find a caretaker',
                            style: TextStyle(
                              color: AppColors.label,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _searchController,
                            textInputAction: TextInputAction.search,
                            onChanged: (value) => _onSearchChanged(
                              value,
                              demo.caretakerDirectory,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Search by name or email',
                            ),
                          ),
                          const SizedBox(height: 16),
                          Builder(
                            builder: (context) {
                              final matches = _filteredCaretakers(
                                demo.caretakerDirectory,
                              );
                              if (matches.isEmpty) {
                                return const _EmptySearchCard();
                              }
                              return Column(
                                children: [
                                  for (var i = 0; i < matches.length; i++) ...[
                                    if (i > 0) const SizedBox(height: 10),
                                    _CaretakerChoiceTile(
                                      account: matches[i],
                                      selected:
                                          _selectedCaretakerId == matches[i].id,
                                      onTap: () {
                                        setState(() {
                                          _selectedCaretakerId = matches[i].id;
                                          _feedback = null;
                                        });
                                      },
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 20),
                          const _ApprovalNotice(),
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: _submitting ? null : () => _submit(demo),
                            child: Text(
                              _submitting ? 'Sending…' : 'Send link request',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({required this.patientName});

  final String patientName;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        'Development preview — shared in-memory link demo for $patientName. '
        'Restarting the app resets this state.',
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.35,
        ),
      ),
    );
  }
}

class _PendingRequestCard extends StatelessWidget {
  const _PendingRequestCard({required this.caretaker});

  final DemoLinkAccount caretaker;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Link request pending',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            caretaker.displayName,
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          if (caretaker.email.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              caretaker.email,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Status: Pending',
            style: TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Waiting for this caretaker to accept or reject. You cannot send '
            'another request while this one is pending.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveLinkCard extends StatelessWidget {
  const _ActiveLinkCard({
    required this.caretaker,
    required this.unlinkPending,
    required this.unlinkRejected,
    required this.submittingUnlink,
    required this.onRequestUnlink,
  });

  final DemoLinkAccount caretaker;
  final bool unlinkPending;
  final bool unlinkRejected;
  final bool submittingUnlink;
  final VoidCallback? onRequestUnlink;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Active caretaker link',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            caretaker.displayName,
            style: const TextStyle(
              color: AppColors.label,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          if (caretaker.email.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              caretaker.email,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Status: Accepted',
            style: TextStyle(
              color: AppColors.label,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 10),
          if (unlinkPending) ...[
            const Text(
              'Unlink request pending caretaker approval',
              style: TextStyle(
                color: AppColors.noticeText,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Your caretaker link stays active until they approve. You cannot '
              'send a replacement request while unlink is pending.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
          ] else ...[
            if (unlinkRejected) ...[
              const Text(
                'Your previous unlink request was rejected. The relationship '
                'remains active. You may request unlink again later.',
                style: TextStyle(
                  color: AppColors.noticeText,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
            ],
            const Text(
              'You already have an active caretaker. A replacement request is '
              'not available while this link remains active.',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 15,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: submittingUnlink ? null : onRequestUnlink,
              child: Text(submittingUnlink ? 'Sending…' : 'Request unlink'),
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkEndedNotice extends StatelessWidget {
  const _LinkEndedNotice({required this.caretakerName});

  final String caretakerName;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        'Your link with $caretakerName has ended. You may select a caretaker '
        'and send a new link request.',
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}

class _RejectedNotice extends StatelessWidget {
  const _RejectedNotice({required this.caretakerName});

  final String caretakerName;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        'Your previous request to $caretakerName was rejected. You may select '
        'a caretaker and send a new request.',
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}

class _InlineFeedback extends StatelessWidget {
  const _InlineFeedback({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.noticeText,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      ),
    );
  }
}

class _EmptySearchCard extends StatelessWidget {
  const _EmptySearchCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.cardFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No matching caretakers',
            style: TextStyle(
              color: AppColors.navy,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Try a different name or email. Only registered demo caretaker '
            'accounts are listed here.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _CaretakerChoiceTile extends StatelessWidget {
  const _CaretakerChoiceTile({
    required this.account,
    required this.selected,
    required this.onTap,
  });

  final DemoLinkAccount account;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected ? AppColors.teal : AppColors.cardBorder;
    final background = selected ? AppColors.roleSelectedFill : AppColors.white;

    return Semantics(
      button: true,
      selected: selected,
      label: '${account.displayName}, ${account.email}',
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: selected ? 2 : 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 22,
                  color: selected ? AppColors.teal : AppColors.inputBorder,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.displayName,
                        style: TextStyle(
                          color: selected
                              ? AppColors.roleSelectedText
                              : AppColors.navy,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        account.email,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovalNotice extends StatelessWidget {
  const _ApprovalNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.noticeFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.noticeBorder),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Caretaker approval required',
            style: TextStyle(
              color: AppColors.noticeText,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Your caretaker must accept the request before the link '
            'becomes active.',
            style: TextStyle(
              color: AppColors.noticeText,
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
