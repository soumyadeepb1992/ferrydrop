import 'package:ferrydrop_engine/ferrydrop_engine.dart';

/// Explains to the user why a pairing, or sending a text, did not work.
String explainFailure(TransferFailure failure) => switch (failure) {
  TransferFailure.declined => 'The other person declined',
  TransferFailure.cancelled => 'Cancelled',
  TransferFailure.notPaired => 'The devices need to pair again',
  TransferFailure.wrongDevice => 'A different device answered',
  TransferFailure.connectionLost =>
    'The connection was lost. Check that both devices use the same Wi-Fi',
  TransferFailure.storageFull => 'There is not enough free space',
  TransferFailure.storageFailed => 'The file could not be saved',
  TransferFailure.sourceChanged => 'A file changed or could not be read',
  TransferFailure.busy => 'The other device is busy. Try again soon',
  TransferFailure.corrupted ||
  TransferFailure.outOfStep ||
  TransferFailure.unknownTransfer ||
  TransferFailure.incompatible =>
    'Something went wrong. Check that both devices have the same version',
};

/// Explains why a transfer with the device called [name] stopped, and what the
/// user can do about it. In whole sentences.
String explainTransferFailure(
  TransferFailure? failure, {
  required bool isIncoming,
  required String name,
}) => switch (failure) {
  TransferFailure.declined => '$name declined.',
  TransferFailure.cancelled => 'Cancelled.',
  TransferFailure.notPaired =>
    '$name no longer knows this device. Select it under Nearby devices to pair '
        'again.',
  TransferFailure.wrongDevice =>
    'A different device answered instead of $name.',
  TransferFailure.connectionLost when isIncoming =>
    'The connection was lost. What arrived is kept for a week. To continue, '
        'send the same files again from $name.',
  TransferFailure.connectionLost =>
    '$name cannot be reached. Open FerryDrop there and use the same Wi-Fi. '
        'Sending the same files again continues where this stopped.',
  TransferFailure.storageFull when isIncoming =>
    'This device is full. Make some space, then send the files again from '
        '$name.',
  TransferFailure.storageFull =>
    '$name is full. Make some space there, then try again.',
  TransferFailure.storageFailed when isIncoming =>
    'This device could not save a file. Check that FerryDrop may use its '
        'storage.',
  TransferFailure.storageFailed =>
    '$name could not save a file. Check its storage, then try again.',
  TransferFailure.sourceChanged when isIncoming =>
    'A file on $name changed or was deleted while it was being sent.',
  TransferFailure.sourceChanged =>
    'A file changed, moved or was deleted while it was being sent. Choose the '
        'files again.',
  TransferFailure.corrupted =>
    'A file arrived damaged, so it was not kept. Send it again.',
  TransferFailure.busy => '$name is busy with another request. Try again soon.',
  _ =>
    'Something went wrong. Check that both devices have the same version of '
        'FerryDrop.',
};

/// Whether sending the same files again could work.
bool canSendAgain(TransferFailure? failure) => switch (failure) {
  TransferFailure.connectionLost ||
  TransferFailure.storageFull ||
  TransferFailure.storageFailed ||
  TransferFailure.corrupted ||
  TransferFailure.busy => true,
  _ => false,
};
