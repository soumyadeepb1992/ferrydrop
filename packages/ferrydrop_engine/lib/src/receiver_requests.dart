import 'dart:async';

import 'transfer_plan.dart';

/// Asks the user whether to pair with a device.
class PairingRequest {
  PairingRequest({
    required this.deviceName,
    required this.code,
    required this.withdrawn,
  });

  final String deviceName;

  /// Six digits. The user must check that the other device shows the same ones.
  final String code;

  /// Completes when the question should disappear from the screen.
  final Future<void> withdrawn;
}

/// Asks the user whether to accept some files.
class IncomingOffer {
  IncomingOffer({
    required this.senderName,
    required this.plan,
    required this.withdrawn,
  });

  /// The name that the sender gave itself.
  final String senderName;
  final TransferPlan plan;

  /// Completes when the question should disappear from the screen.
  final Future<void> withdrawn;
}
