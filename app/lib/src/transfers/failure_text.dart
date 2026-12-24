import 'package:ferrydrop_engine/ferrydrop_engine.dart';

/// Explains to the user why a transfer or a pairing stopped.
String explainFailure(TransferFailure failure) => switch (failure) {
  TransferFailure.declined => 'The other person declined',
  TransferFailure.cancelled => 'Cancelled',
  TransferFailure.notPaired => 'The devices need to pair again',
  TransferFailure.wrongDevice => 'A different device answered',
  TransferFailure.connectionLost => 'The connection was lost',
  TransferFailure.storageFull => 'There is not enough free space',
  TransferFailure.storageFailed => 'The file could not be saved',
  TransferFailure.sourceChanged => 'A file changed or could not be read',
  TransferFailure.busy => 'The other device is busy. Try again soon',
  _ => 'Something went wrong. Check that both devices have the same version',
};
