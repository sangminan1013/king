import "dart:async";

import "package:flutter/material.dart";

import "../../l10n/strings.dart";
import "../controller/king_controller.dart";
import "../services/king_api_service.dart";
import "../widgets/royal_widgets.dart";
import "create_room_screen.dart";
import "room_screen.dart";
import "summary_screen.dart";

class RoomAgendaActions extends StatefulWidget {
  const RoomAgendaActions({
    required this.controller,
    this.followLatest = true,
    super.key,
  });

  final KingController controller;
  final bool followLatest;

  @override
  State<RoomAgendaActions> createState() => _RoomAgendaActionsState();
}

class _RoomAgendaActionsState extends State<RoomAgendaActions> {
  bool _busy = false;
  Timer? _agendaPoll;

  @override
  void initState() {
    super.initState();
    if (widget.followLatest && !widget.controller.isOwner) {
      _agendaPoll = Timer.periodic(const Duration(seconds: 6), (_) {
        if (ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_openOrStart(start: false, background: true));
        }
      });
    }
  }

  @override
  void dispose() {
    _agendaPoll?.cancel();
    super.dispose();
  }

  Future<void> _openOrStart({
    required bool start,
    bool background = false,
  }) async {
    final controller = widget.controller;
    final currentId = controller.roomId;
    if (currentId == null || _busy || controller.isRoomBusy) return;

    setState(() => _busy = true);
    try {
      final latest = await controller.getCurrentAgenda(currentId);
      if (!mounted || controller.roomId != currentId ||
          (background && ModalRoute.of(context)?.isCurrent != true)) return;
      if (latest.id != currentId) {
        if (!await controller.openRoom(latest.id)) {
          if (mounted && !background) _showError();
          return;
        }
      } else if (start) {
        final started = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => CreateRoomScreen(controller: controller, nextAgenda: true),
          ),
        );
        if (!mounted || started != true) return;
      } else {
        if (!background) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.strings.noNewAgenda)),
          );
        }
        return;
      }

      if (!mounted || (background && ModalRoute.of(context)?.isCurrent != true)) {
        return;
      }
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => controller.isRecordSaved
            ? SummaryScreen(controller: controller)
            : RoomScreen(controller: controller),
      ));
    } on KingApiException catch (error) {
      if (mounted && !background) _showError(error.displayKey ?? error.message);
    } catch (_) {
      if (mounted && !background) _showError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError([String? displayKey]) {
    final l = context.strings;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(l.errorMessage(
        displayKey ?? widget.controller.roomError ?? l.agendaLoadError,
      )),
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
