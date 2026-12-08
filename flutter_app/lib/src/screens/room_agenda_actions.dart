import "package:flutter/material.dart";

import "../../l10n/strings.dart";
import "../controller/king_controller.dart";
import "../widgets/royal_widgets.dart";
import "room_screen.dart";
import "summary_screen.dart";

class RoomAgendaActions extends StatefulWidget {
  const RoomAgendaActions({required this.controller, super.key});

  final KingController controller;

  @override
  State<RoomAgendaActions> createState() => _RoomAgendaActionsState();
}

class _RoomAgendaActionsState extends State<RoomAgendaActions> {
  bool _busy = false;

  Future<void> _openOrStart({required bool start}) async {
    final controller = widget.controller;
    final currentId = controller.roomId;
    if (currentId == null || _busy) return;

    setState(() => _busy = true);
    try {
      final latest = await controller.getCurrentAgenda(currentId);
      if (!mounted || controller.roomId != currentId) return;
      if (latest.id != currentId) {
        if (!await controller.openRoom(latest.id)) {
          if (mounted) _showError();
          return;
        }
      } else if (start) {
        final topic = await showDialog<String>(
          context: context,
          builder: (_) => const _NextAgendaDialog(),
        );
        if (!mounted || topic == null || controller.roomId != currentId) return;
        if (!await controller.startNextAgenda(topic)) {
          if (mounted) _showError();
          return;
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.strings.noNewAgenda)),
        );
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => controller.isRecordSaved
            ? SummaryScreen(controller: controller)
            : RoomScreen(controller: controller),
      ));
    } catch (_) {
      if (mounted) _showError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError() {
    final l = context.strings;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(l.errorMessage(widget.controller.roomError ?? l.agendaLoadError)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.strings;
    final host = widget.controller.isOwner;
    return RoyalButton(
      label: host ? l.startNextAgenda : l.checkNextAgenda,
      icon: host ? Icons.add : Icons.refresh,
      onPressed: _busy || widget.controller.isRoomBusy
          ? null
          : () => _openOrStart(start: host),
    );
  }
}

class _NextAgendaDialog extends StatefulWidget {
  const _NextAgendaDialog();

  @override
  State<_NextAgendaDialog> createState() => _NextAgendaDialogState();
}

class _NextAgendaDialogState extends State<_NextAgendaDialog> {
  String _topic = "";

  @override
  Widget build(BuildContext context) {
    final l = context.strings;
    return AlertDialog(
      title: Text(l.startNextAgenda),
      scrollable: true,
      content: TextField(
        autofocus: true,
        maxLength: 120,
        decoration: InputDecoration(labelText: l.topic),
        onChanged: (value) => setState(() => _topic = value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _topic.isEmpty ? null : () => Navigator.of(context).pop(_topic),
          child: Text(l.startNextAgenda),
        ),
      ],
    );
  }
}
