/// The FerryDrop transfer engine. Pure Dart, with no UI code.
library;

export 'src/background/background_engine.dart';
export 'src/browser_share.dart';
export 'src/device_identity.dart' show DeviceIdentity;
export 'src/file_names.dart';
export 'src/move.dart' show pathOnNewPhone;
export 'src/paired_device.dart';
export 'src/pairing.dart' show PairingInvite;
export 'src/protocol.dart'
    show TransferException, TransferFailure, maxFiles, maxTextMessage;
export 'src/receiver.dart' show Receiver;
export 'src/receiver_requests.dart' show IncomingOffer, PairingRequest;
export 'src/incoming_transfer.dart' show IncomingTransfer;
export 'src/sendable_file.dart';
export 'src/sender.dart'
    show
        FoundPeer,
        OutgoingTransfer,
        PairingAttempt,
        PeerAddress,
        Sender,
        newTransferId;
export 'src/transfer_plan.dart' show OfferedFile, TransferPlan;
