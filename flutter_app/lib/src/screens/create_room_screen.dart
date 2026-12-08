import "package:flutter/material.dart";

import "../../l10n/strings.dart";

import "../controller/king_controller.dart";
import "../data/demo_data.dart";
import "../models/king_personality.dart";
import "../theme/king_theme.dart";
import "../widgets/royal_widgets.dart";
import "room_screen.dart";

class CreateRoomScreen extends StatefulWidget {
  const CreateRoomScreen({
    required this.controller,
    this.nextAgenda = false,
    super.key,
  });

  final KingController controller;
  final bool nextAgenda;

  @override
  State<CreateRoomScreen> createState() => _CreateRoomScreenState();
}

class _CreateRoomScreenState extends State<CreateRoomScreen> {
  late final TextEditingController groupController;
  late final TextEditingController topicController;
  late KingPersonality nextKing;
  late final String? originalRoomId;

  @override
  void initState() {
    super.initState();
    groupController = TextEditingController(text: widget.controller.groupName);
    topicController = TextEditingController(
      text: widget.nextAgenda ? "" : widget.controller.topic,
    );
    nextKing = widget.controller.kingPersonality;
    originalRoomId = widget.controller.roomId;
    widget.controller.addListener(refresh);
  }

  bool initializedFields = false;

  void showWarGreymon() {
    if (widget.nextAgenda) setState(() => nextKing = KingPersonality.wise);
    showDialog<void>(
      context: context,
      builder: (context) {
        final l = context.strings;
        return AlertDialog(
          title: Text(l.warGreymon),
          scrollable: true,
          content: TweenAnimationBuilder<double>(
            tween: Tween(begin: .72, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 550),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Text(
              l.warGreymonDeclaration,
              textAlign: TextAlign.center,
              style: KingTheme.decisionSummary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        );
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (initializedFields || widget.nextAgenda) return;
    initializedFields = true;
    if (widget.controller.roomId == null &&
        groupController.text == DemoData.groupName) {
      groupController.text = context.strings.demoGroup;
    }
    if (widget.controller.roomId == null &&
        topicController.text == DemoData.topic) {
      topicController.text = context.strings.demoTopic;
    }
  }

  void refresh() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(refresh);
    groupController.dispose();
    topicController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.strings;
    final next = widget.nextAgenda;
    final titleMissing = !next && groupController.text.trim().isEmpty;
    final topicMissing = topicController.text.trim().isEmpty;
    final canCreate = !titleMissing && !topicMissing;
    final busy = widget.controller.isRoomBusy;

    return PopScope(
      canPop: !next || !busy,
      child: RoyalScaffold(
        title: next ? l.startNextAgenda : l.convene,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 40),
          children: [
            Text(next ? widget.controller.groupName : l.createHeading,
                style: Theme.of(context).textTheme.headlineLarge),
            const SizedBox(height: 28),
            if (!next) ...[
              Text(l.groupName, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              TextField(
                controller: groupController,
                maxLength: 24,
                onChanged: (value) {
                  widget.controller.updateGroupName(value);
                  setState(() {});
                },
              ),
              const SizedBox(height: 6),
            ],
            Text(l.topic, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            TextField(
              controller: topicController,
              maxLength: 120,
              minLines: 3,
              maxLines: 4,
              onChanged: (value) {
                if (!next) widget.controller.updateTopic(value);
                setState(() {});
              },
            ),
            const SizedBox(height: 10),
            if (!next)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 17),
                decoration: const BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(color: KingColors.subtleBorder),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.members, style: Theme.of(context).textTheme.labelLarge),
                    Text(l.membersDescription,
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 10),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: KingColors.border),
                        borderRadius: BorderRadius.circular(4),
                        color: KingColors.paperLight,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: l.fewerMembers,
                            onPressed: widget.controller.memberLimit <= 2
                                ? null
                                : () => widget.controller.changeMemberLimit(-1),
                            icon: const Icon(Icons.remove),
                            color: KingColors.burgundy,
                          ),
                          Expanded(
                            child: Text(
                              l.memberCount(widget.controller.memberLimit),
                              style: Theme.of(context).textTheme.titleMedium,
                              textAlign: TextAlign.center,
                            ),
                          ),
                          IconButton(
                            tooltip: l.moreMembers,
                            onPressed: widget.controller.memberLimit >=
                                    KingController.maxMembers
                                ? null
                                : () => widget.controller.changeMemberLimit(1),
                            icon: const Icon(Icons.add),
                            color: KingColors.burgundy,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 24),
            Text(l.chooseKing, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(l.chooseKingDescription,
                style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 12),
            KingPicker(
              selected: next ? nextKing : widget.controller.kingPersonality,
              onWarGreymon: busy ? null : showWarGreymon,
              onSelected: busy
                  ? null
                  : next
                      ? (king) => setState(() => nextKing = king)
                      : widget.controller.selectKing,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: KingColors.wash,
                border:
                    Border(left: BorderSide(color: KingColors.gold, width: 2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.edit_note, color: KingColors.burgundy),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l.petitionPrivacy,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 23),
            if (titleMissing || topicMissing) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  [
                    if (titleMissing) l.roomTitleRequired,
                    if (topicMissing) l.roomTopicRequired,
                  ].join("\n"),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
              const SizedBox(height: 8),
            ],
            RoyalButton(
              label: busy
                  ? l.creating
                  : next
                      ? l.startNextAgenda
                      : l.convene,
              icon: Icons.workspace_premium_outlined,
              onPressed: canCreate && !busy
                  ? () async {
                      if (next) {
                        if (widget.controller.roomId != originalRoomId) return;
                        final started = await widget.controller.startNextAgenda(
                          topicController.text,
                          king: nextKing,
                        );
                        if (context.mounted && started) {
                          Navigator.of(context).pop(true);
                        }
                        return;
                      }
                      widget.controller.updateGroupName(groupController.text);
                      widget.controller.updateTopic(topicController.text);
                      final created = await widget.controller.createRoom(
                        languageCode:
                            Localizations.localeOf(context).languageCode,
                      );
                      if (!context.mounted || !created) return;
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              RoomScreen(controller: widget.controller),
                        ),
                      );
                    }
                  : null,
            ),
            if (busy) ...[
              const SizedBox(height: 12),
              Text(l.creationContinues, textAlign: TextAlign.center),
            ],
            if (widget.controller.roomError != null) ...[
              const SizedBox(height: 12),
              Text(
                l.errorMessage(widget.controller.roomError!),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: KingColors.burgundy,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
