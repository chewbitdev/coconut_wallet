import 'dart:io';
import 'dart:typed_data';

import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/platform_tags.dart';

import 'nfc_protocol.dart';

/// Unifies Android's `IsoDep.transceive` (raw bytes with trailing SW1SW2)
/// and iOS's `Iso7816.sendCommandRaw` (payload + SW1/SW2 already split out)
/// behind a single `transceive(Uint8List)` call.
class NfcTransport {
  final IsoDep? _android;
  final Iso7816? _ios;

  NfcTransport._({IsoDep? android, Iso7816? ios}) : _android = android, _ios = ios;

  /// Returns null if [tag] doesn't expose a compatible ISO-DEP/ISO7816 tech.
  static NfcTransport? from(NfcTag tag) {
    if (Platform.isAndroid) {
      final tech = IsoDep.from(tag);
      if (tech == null) return null;
      return NfcTransport._(android: tech);
    }
    if (Platform.isIOS) {
      final tech = Iso7816.from(tag);
      if (tech == null) return null;
      return NfcTransport._(ios: tech);
    }
    return null;
  }

  Future<ApduResponse> transceive(Uint8List command) async {
    if (_android != null) {
      final raw = await _android.transceive(data: command);
      if (raw.length < 2) {
        throw StateError('NFC transceive returned malformed response (${raw.length} bytes)');
      }
      final payload = Uint8List.sublistView(raw, 0, raw.length - 2);
      return ApduResponse(payload: payload, sw1: raw[raw.length - 2], sw2: raw[raw.length - 1]);
    }

    if (_ios != null) {
      final res = await _ios.sendCommandRaw(command);
      return ApduResponse(payload: res.payload, sw1: res.statusWord1, sw2: res.statusWord2);
    }

    throw StateError('NfcTransport has no underlying tech attached');
  }
}
