import "dart:async";
import "dart:math";

import "package:flutter/material.dart";

import "../../l10n/strings.dart";

import "../controller/king_controller.dart";
import "../theme/king_theme.dart";
import "../widgets/royal_widgets.dart";
import "result_screen.dart";
import "room_agenda_actions.dart";
import "summary_screen.dart";

class WaitingScreen extends StatefulWidget {
  const WaitingScreen({required this.controller, super.key});

  final KingController controller;

  @override
  State<WaitingScreen> createState() => _WaitingScreenState();
}

class _WaitingScreenState extends State<WaitingScreen> with WidgetsBindingObserver {
  bool checking = false;
  bool leaving = false;
  Timer? statusPoll;
  Timer? pendingRetry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkStatus();
    });
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  bool get canCheckAutomatically =>
      mounted &&
      ModalRoute.of(context)?.isCurrent == true &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  bool get capacityRetryScheduled =>
      widget.controller.verdictRetryAfter != null && pendingRetry?.isActive == true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !capacityRetryScheduled && canCheckAutomatically) {
      if (widget.controller.verdictRunning) {
        unawaited(checkStatus(refreshOnly: true));
      } else if (widget.controller.verdictRetryAfter != null) {
        unawaited(checkStatus());
      }
    }
  }

  @override
  void dispose() {
    statusPoll?.cancel();
    pendingRetry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(refresh);
    super.dispose();
  }

  Future<void> checkStatus({bool refreshOnly = false}) async {
    final controller = widget.controller;
    if (checking || leaving || controller.isCancelled || capacityRetryScheduled) return;
    statusPoll?.cancel();
    setState(() => checking = true);
    try {
      final refreshed = await controller.refreshRoom();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true || !refreshed) {
        return;
      }
      if (controller.verdict != null) {
        showResult(archived: controller.roomStatus == "finalized");
      } else if (!refreshOnly &&
          !controller.verdictRunning &&
          !controller.isCancelled &&
          controller.hasSubmitted &&
          controller.allOpinionsSubmitted) {
        final ready = await controller.generateVerdict();
        if (!mounted) return;
        if (ready) {
          if (ModalRoute.of(context)?.isCurrent == true) {
            showResult(archived: controller.roomStatus == "finalized");
          }
        } else if (controller.verdictRetryAfter case final retryAfter?) {
          pendingRetry = Timer(
            retryAfter + Duration(milliseconds: Random().nextInt(2000)),
            () {
              if (canCheckAutomatically) {
                unawaited(checkStatus());
              } else if (mounted) {
                setState(() {});
              }
            },
          );
        }
      }
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          controller.verdictRunning &&
          !controller.isCancelled &&
          !leaving) {
        statusPoll = Timer(const Duration(seconds: 4), () {
          if (canCheckAutomatically) {
            unawaited(checkStatus(refreshOnly: true));
          }
        });
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  void showResult({required bool archived}) {
    if (leaving) return;
    leaving = true;
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => archived
          ? SummaryScreen(controller: widget.controller)
          : ResultScreen(controller: widget.controller),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.strings;
    final controller = widget.controller;
    final error = controller.roomError ?? controller.verdictError;
    final waitingForCapacity = controller.verdictRetryAfter != null;
    if (controller.isCancelled) {
      return RoyalScaffold(
        title: l.deliberation,
        footer: controller.isOwner
            ? null
            : RoomAgendaActions(controller: controller),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            CancelledRoomNotice(topic: controller.topic),
            if (controller.isOwner) RoomAgendaActions(controller: controller),
          ],
        ),
      );
    }
    return RoyalScaffold(
      title: l.deliberation,
      kicker:
          "${l.profile(controller.kingPersonality).name} · ${controller.roomCode}",
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
        children: [
          const RoyalCrest(),
          const SizedBox(height: 20),
          Text(
            controller.isGeneratingVerdict || controller.verdictRunning
                ? l.deliberating
                : l.sealed,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 12),
          Text(controller.topic, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          Text(
            l.submissionStatus(
                controller.submittedCount, controller.memberLimit),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: controller.memberLimit > 0
                ? (controller.submittedCount / controller.memberLimit)
                    .clamp(0, 1)
                    .toDouble()
                : 0,
            color: KingColors.burgundy,
          ),
          const SizedBox(height: 16),
          Semantics(
            liveRegion: waitingForCapacity,
            child: Text(
              waitingForCapacity
                  ? l.verdictBusy
                  : controller.allOpinionsSubmitted
                      ? l.allSubmitted
                      : l.waitingMembers(controller.memberLimit),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 24),
          if (checking) const Center(child: CircularProgressIndicator()),
          if (error != null && !checking) ...[
            Text(l.errorMessage(error),
                textAlign: TextAlign.center,
                style: const TextStyle(color: KingColors.burgundy)),
            const SizedBox(height: 12),
          ],
          RoyalButton(
            label: checking ? l.checking : l.checkStatus,
            icon: Icons.refresh,
            onPressed: checking || leaving || capacityRetryScheduled
                ? null
                : () => checkStatus(refreshOnly: controller.verdictRunning),
          ),
          const SizedBox(height: 12),
          Text(
            capacityRetryScheduled ? l.verdictAutomaticCheck : l.checkHelp,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 24),
          InviteCodeTile(code: controller.roomCode),
          if (controller.canCancelRoom)
            CancelRoomButton(controller: controller),
          if (controller.hasSubmitted &&
              controller.opinion.trim().isNotEmpty) ...[
            const SizedBox(height: 16),
            RoyalPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Kicker(l.yourPetition),
                  const SizedBox(height: 8),
                  SelectableText(controller.opinion.trim()),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
