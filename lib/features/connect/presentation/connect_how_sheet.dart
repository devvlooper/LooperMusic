import 'dart:async';

import 'package:flutter/material.dart';
import 'package:looper_player/core/providers/providers.dart';
import 'package:looper_player/core/theme/app_tokens.dart';
import 'package:looper_player/core/utils/l10n.dart';
import 'package:looper_player/core/utils/logger_helper.dart';
import 'package:looper_player/ui/widgets/sheets/app_bottom_sheet.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../connect_runtime.dart';
import 'connect_pair_sheet.dart';
import 'connect_ui.dart';

/// Says how the chat works and what keeps it private. Every line must stay
/// true to the code: change them together.
Future<void> showConnectHowSheet(BuildContext context) => _show<void>(
  context,
  (context) {
    final l10n = context.l10n;
    return [
      ConnectSheetTitle(
        title: l10n.connectChatHowTitle,
        subtitle: l10n.connectChatHowText,
      ),
      const SizedBox(height: AppSpacing.s16),
      const _Between(),
      const SizedBox(height: AppSpacing.s16),
      _Points([
        (LucideIcons.link2, l10n.connectHowServer, l10n.connectHowServerText),
        (LucideIcons.userCheck, l10n.connectHowWho, l10n.connectHowWhoText),
        (
          LucideIcons.smartphone,
          l10n.connectHowSaved,
          l10n.connectHowSavedText,
        ),
        (
          LucideIcons.lock,
          l10n.connectHowEncrypted,
          l10n.connectHowEncryptedText,
        ),
        // A build without the helper has nothing to tell about it.
        if (ConnectRuntime.instance.direct.meeting.isAvailable)
          (
            LucideIcons.compass,
            l10n.connectHowHelper,
            l10n.connectHowHelperText,
          ),
      ]),
    ];
  },
  (context) => [
    ConnectButton(
      label: context.l10n.gotIt,
      onPressed: () => Navigator.pop(context),
    ),
  ],
);

/// Asks once, after the first internet link, whether the connection helper may
/// be used. True for "Turn on", null when swiped away.
@visibleForTesting
Future<bool?> showConnectHelperSheet(BuildContext context) => _show<bool>(
  context,
  (context) {
    final l10n = context.l10n;
    return [
      const Center(
        child: ConnectDeviceBadge(icon: LucideIcons.compass, size: 64),
      ),
      const SizedBox(height: AppSpacing.s16),
      ConnectSheetTitle(
        title: l10n.connectHelperAsk,
        subtitle: l10n.connectHelperAskText,
      ),
      const SizedBox(height: AppSpacing.s16),
      _Points([
        (
          LucideIcons.smartphone,
          l10n.connectHelperGets,
          l10n.connectHelperGetsText,
        ),
        (
          LucideIcons.shieldCheck,
          l10n.connectHelperNever,
          l10n.connectHelperNeverText,
        ),
        (
          LucideIcons.compass,
          l10n.connectHelperWhere,
          l10n.connectHelperWhereText,
        ),
      ]),
      const SizedBox(height: AppSpacing.s14),
      Text(
        l10n.connectHelperFooter,
        textAlign: TextAlign.center,
        style: connectSubtitleStyle.copyWith(height: 20 / 14),
      ),
    ];
  },
  (context) => [
    ConnectButton(
      label: context.l10n.connectTurnOn,
      onPressed: () => Navigator.pop(context, true),
    ),
    const SizedBox(height: AppSpacing.s10),
    ConnectButton(
      label: context.l10n.connectNotNow,
      primary: false,
      onPressed: () => Navigator.pop(context, false),
    ),
  ],
);

/// Shows [showConnectHelperSheet] once: the helper stays off until then.
abstract final class ConnectHelperPrompt {
  static AppLifecycleListener? _lifecycle;
  static Timer? _timer;
  static bool _open = false;

  static void start() {
    if (_lifecycle != null) return;
    _lifecycle = AppLifecycleListener(onResume: _update);
    ConnectRuntime.instance.addListener(_update);
  }

  static bool get _isDue {
    final runtime = ConnectRuntime.instance;
    final meeting = runtime.direct.meeting;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return !_open &&
        meeting.isAvailable &&
        !meeting.isAnswered &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        runtime.availableTargets.any((t) => t.isInternet && t.isConnected);
  }

  static void _update() {
    if (_timer != null || !_isDue) return;
    // Linking shows sheets and messages of its own: those go first.
    _timer = Timer(const Duration(seconds: 4), () {
      _timer = null;
      final navigator = rootNavigatorKey.currentState;
      if (navigator == null || !_isDue) return;
      // Something else is open: not over it. Tried again later.
      if (navigator.canPop()) {
        _timer = Timer(const Duration(seconds: 15), () {
          _timer = null;
          _update();
        });
        return;
      }
      unawaited(_ask(navigator.context));
    });
  }

  static Future<void> _ask(BuildContext context) async {
    _open = true;
    try {
      final on = await showConnectHelperSheet(context);
      // Swiped away counts as "Not now"; the settings have the switch.
      await ConnectRuntime.instance.direct.meeting.setEnabled(on ?? false);
    } catch (error, stack) {
      LoggerHelper.write('Connection helper question failed', error, stack);
    } finally {
      _open = false;
    }
  }
}

/// [body] scrolls where the screen is too short; [buttons] stay in sight.
Future<T?> _show<T>(
  BuildContext context,
  List<Widget> Function(BuildContext context) body,
  List<Widget> Function(BuildContext context) buttons,
) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  builder: (context) => AppBottomSheetContainer(
    overrideUseBlur: false,
    color: ConnectColors.sheet,
    handleColor: ConnectColors.handle,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: body(context),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s20),
          ...buttons(context),
        ],
      ),
    ),
  ),
);

class _Points extends StatelessWidget {
  const _Points(this.points);

  final List<(IconData, String, String)> points;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: ConnectColors.card,
      borderRadius: BorderRadius.circular(15),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s6),
      child: Column(
        children: [
          for (final (icon, title, text) in points)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s14,
                vertical: AppSpacing.s10,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConnectDeviceBadge(icon: icon, size: 36),
                  const SizedBox(width: AppSpacing.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: connectTitleStyle),
                        const SizedBox(height: AppSpacing.s4),
                        Text(
                          text,
                          style: connectSubtitleStyle.copyWith(
                            color: Colors.white.withValues(alpha: 0.6),
                            height: 19 / 14,
                          ),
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

/// Two phones and a line from one to the other, with nothing in between.
class _Between extends StatelessWidget {
  const _Between();

  @override
  Widget build(BuildContext context) {
    Widget phone(String name) => SizedBox(
      width: 96,
      child: Column(
        children: [
          const Icon(LucideIcons.smartphone, size: 26, color: Colors.white),
          const SizedBox(height: AppSpacing.s4),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: connectSubtitleStyle,
          ),
        ],
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        phone(context.l10n.connectChatYou),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.s12),
          child: Row(
            children: [
              for (var i = 0; i < 9; i++)
                Container(
                  width: 6,
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  color: ConnectColors.online,
                ),
            ],
          ),
        ),
        phone(context.l10n.connectChatHowFriend),
      ],
    );
  }
}
