import 'package:flutter/widgets.dart';

import '../../core/anim.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../l10n/x.dart';
import '../tg_cells.dart';
import 'common.dart';

OnboardingStep buildPermissionsStep() => OnboardingStep(
      title: (strings) => strings.onboardPermTitle,
      body: (strings) => strings.onboardPermBody,
      build: (_, flow) => const _NotificationPermission(),
    );

class _NotificationPermission extends StatefulWidget {
  const _NotificationPermission();

  @override
  State<_NotificationPermission> createState() =>
      _NotificationPermissionState();
}

class _NotificationPermissionState extends State<_NotificationPermission>
    with WidgetsBindingObserver {
  AppPermState _state = AppPermState.denied;
  int _probeVersion = 0;
  bool _asking = false;
  bool _showSettings = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _probe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _probe();
  }

  Future<void> _probe() async {
    if (_asking) return;
    final version = ++_probeVersion;
    final status = await notificationPermissionStatus();
    if (mounted && version == _probeVersion && status != _state) {
      setState(() => _state = status);
    }
  }

  Future<void> _ask() async {
    if (_asking || _state == AppPermState.granted) return;
    _probeVersion++;
    setState(() => _asking = true);
    final status = await requestNotificationPermission();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _state = status;
      _showSettings = status == AppPermState.denied;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l;
    final granted = _state == AppPermState.granted;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      children: [
        TgSection(
          children: [
            _PermRow(
              state: _state,
              onAsk: granted || _asking ? null : _ask,
            ),
            TgExpandable(
              expanded: _showSettings && !granted,
              child: TgTextCell(
                title: strings.attachOpenSettings,
                icon: Ic.gear,
                divider: false,
                onTap: _asking ? null : openAppSettings,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PermRow extends StatelessWidget {
  const _PermRow({required this.state, this.onAsk});

  final AppPermState state;
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    final palette = context.p;
    final strings = context.l;
    final granted = state == AppPermState.granted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: palette.accent.withAlpha(28),
              borderRadius: BorderRadius.circular(10)),
          child:
              Center(child: TgIcon(Ic.bell, color: palette.accent, size: 20)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(strings.onboardPermNotifName,
                style: TextStyle(
                    color: palette.title,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none)),
            const SizedBox(height: 2),
            Text(strings.onboardPermNotifWhy,
                style: TextStyle(
                    color: palette.subtitle,
                    fontSize: 13,
                    decoration: TextDecoration.none,
                    height: 1.3)),
          ]),
        ),
        const SizedBox(width: 10),
        Tap(
          scale: .94,
          onTap: onAsk,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: granted ? palette.accent.withAlpha(24) : palette.accent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              permissionStateLabel(state, strings),
              style: TextStyle(
                color: granted
                    ? palette.accent
                    : (palette.dark
                        ? const Color(0xFF0F1A24)
                        : const Color(0xFFFFFFFF)),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
