import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/sample_caretaker_accounts.dart';

/// Patient manage-caretaker-links screen (locked workflow direction).
///
/// Patient selects an existing caretaker account and sends a link request;
/// the caretaker later accepts or rejects. Figure 4.12(a) shows the reverse
/// direction visually — this screen keeps that styling but uses the locked
/// patient-initiated flow.
///
/// Presentation and local sample search only. Does not create pending
/// requests, activate links, grant access, or implement unlink/replacement.
class CaretakerLinksScreen extends StatefulWidget {
  const CaretakerLinksScreen({super.key});

  @override
  State<CaretakerLinksScreen> createState() => _CaretakerLinksScreenState();
}

class _CaretakerLinksScreenState extends State<CaretakerLinksScreen> {
  final _searchController = TextEditingController();
  String? _selectedCaretakerId;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SampleCaretakerAccount> get _filteredCaretakers {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return kSampleCaretakerAccounts;
    }
    return kSampleCaretakerAccounts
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

  void _onSearchChanged(String value) {
    setState(() {
      _query = value;
      final stillVisible = _filteredCaretakers.any(
        (account) => account.id == _selectedCaretakerId,
      );
      if (!stillVisible) {
        _selectedCaretakerId = null;
      }
    });
  }

  void _submit() {
    if (_selectedCaretakerId == null) {
      _showMessage('Select a caretaker before sending a link request.');
      return;
    }

    // Preview only — no request is stored, delivered, or activated.
    _showMessage('Preview only. Link request submission is not connected yet.');
  }

  @override
  Widget build(BuildContext context) {
    final matches = _filteredCaretakers;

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
                        const _PreviewBanner(),
                        const SizedBox(height: 24),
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
                          onChanged: _onSearchChanged,
                          decoration: const InputDecoration(
                            hintText: 'Search by name or email',
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (matches.isEmpty)
                          const _EmptySearchCard()
                        else ...[
                          for (var i = 0; i < matches.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _CaretakerChoiceTile(
                              account: matches[i],
                              selected: _selectedCaretakerId == matches[i].id,
                              onTap: () {
                                setState(() {
                                  _selectedCaretakerId = matches[i].id;
                                });
                              },
                            ),
                          ],
                        ],
                        const SizedBox(height: 20),
                        const _ApprovalNotice(),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: _submit,
                          child: const Text('Send link request'),
                        ),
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
  const _PreviewBanner();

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
      child: const Text(
        'Preview — sample caretaker accounts',
        style: TextStyle(
          color: AppColors.noticeText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.35,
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
            'Try a different name or email. Only sample accounts are listed '
            'in this preview.',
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

  final SampleCaretakerAccount account;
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
