import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';

import '../../core/theme/app_theme.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_header.dart';
import '../shared/scamshield_navigation.dart';
import 'report_form.dart';
import 'report_privacy_dialog.dart';
import 'report_target_validation.dart';

class ReportScreen extends StatefulWidget {
  const ReportScreen({
    super.key,
    required this.accessToken,
    this.initialTarget,
    this.initialValue,
    this.initialDescription,
    this.initialPhoneNumber,
    this.loadCallEvidence,
    this.onSignOut,
    this.onLightModeChanged,
    this.embeddedInShell = false,
  });

  final String accessToken;
  final ReportTargetType? initialTarget;
  final String? initialValue;
  final String? initialDescription;
  final String? initialPhoneNumber;
  final Future<ReportCallEvidence> Function(String accessToken)?
  loadCallEvidence;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final bool embeddedInShell;

  @override
  State<ReportScreen> createState() => ReportScreenState();
}

class ReportScreenState extends State<ReportScreen> {
  bool _sending = false;
  final _formKey = GlobalKey<ReportFormState>();

  bool get hasDraft => _formKey.currentState?.hasDraft == true;

  Future<void> refreshCategories() =>
      _formKey.currentState?.refreshCategories() ?? Future<void>.value();

  Future<bool> confirmTabChange() async {
    if (!hasDraft) return true;

    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Bỏ báo cáo đang soạn?'),
            content: const Text(
              'Nội dung đã nhập và tệp đính kèm sẽ bị mất khi chuyển mục.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Ở lại'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Bỏ báo cáo'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const ScamShieldHeader(),
      endDrawer: widget.embeddedInShell
          ? null
          : GuestMenu(
              onSignOut: widget.onSignOut,
              onLightModeChanged: widget.onLightModeChanged,
            ),
      bottomNavigationBar: widget.embeddedInShell
          ? null
          : ScamShieldNavigation(
              selected: ScamShieldTab.report,
              onSignOut: widget.onSignOut,
              onLightModeChanged: widget.onLightModeChanged,
              confirmTabChange: confirmTabChange,
            ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      const _ReportHero(),
                      const SizedBox(height: 18),
                      ReportForm(
                        key: _formKey,
                        pinSubmit: true,
                        onBusyChanged: (busy) =>
                            setState(() => _sending = busy),
                        initialTarget: widget.initialTarget,
                        initialValue: widget.initialValue,
                        initialDescription: widget.initialDescription,
                        accessToken:
                            context.watch<AuthState?>()?.session?.accessToken ??
                            widget.accessToken,
                        initialPhoneNumber: widget.initialPhoneNumber,
                        loadCallEvidence: widget.loadCallEvidence,
                        embeddedInShell: widget.embeddedInShell,
                        onShowPrivacyNotice: () =>
                            showReportPrivacyNotice(context),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: _sending
                        ? null
                        : () => _formKey.currentState?.submit(),
                    icon: const Icon(Icons.send_outlined),
                    label: Text(_sending ? 'Đang gửi báo cáo…' : 'Gửi báo cáo'),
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

class _ReportHero extends StatelessWidget {
  const _ReportHero();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.navy, Color(0xFF194984)],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: const Padding(
        padding: EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0x223BAEFF),
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
              child: Padding(
                padding: EdgeInsets.all(11),
                child: Icon(
                  Icons.shield_outlined,
                  color: AppTheme.shieldBlue,
                  size: 26,
                ),
              ),
            ),
            SizedBox(height: 16),
            Text(
              'Báo Cáo Đối Tượng Lừa Đảo',
              style: TextStyle(
                fontSize: 27,
                fontWeight: FontWeight.w800,
                height: 1.15,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 8),
            Text(
              'Chung tay làm sạch không gian mạng.',
              style: TextStyle(color: Color(0xFFD8E8FF)),
            ),
          ],
        ),
      ),
    );
  }
}
