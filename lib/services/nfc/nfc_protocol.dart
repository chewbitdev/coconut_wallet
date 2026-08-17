/// Coconut Wallet NFC Signing Card / Ring protocol.
///
/// This defines a custom APDU (ISO 7816-4 style) protocol between the wallet
/// app and a self-issued JavaCard applet running on an NFC card, ring, or
/// similar form factor. There is no third-party spec to follow (e.g. Tangem),
/// so this file *is* the spec: a JavaCard applet must implement matching
/// SELECT / INS handling for the wallet to interoperate with it.
///
/// ─────────────────────────────────────────────────────────────────────────
/// Applet Identifier (AID)
/// ─────────────────────────────────────────────────────────────────────────
/// F0 43 4F 43 4F 4E 55 54  (0xF0 private-use prefix + ASCII "COCONUT")
///
/// ─────────────────────────────────────────────────────────────────────────
/// CLA (class byte)
/// ─────────────────────────────────────────────────────────────────────────
/// 0x80 = proprietary command, last (or only) block of a chain
/// 0x90 = proprietary command, more blocks follow (ISO 7816-4 command
///        chaining - ISO's own "chaining" bit, bit 0x10 of CLA)
///
/// ─────────────────────────────────────────────────────────────────────────
/// INS (instruction byte)
/// ─────────────────────────────────────────────────────────────────────────
/// 0xA4  SELECT            P1=0x04 (select by AID), data = AID bytes
/// 0xC0  GET_RESPONSE       standard ISO 7816-4 "get more data" (used when a
///                          previous response returned SW=61XX)
/// 0xC2  GET_XPUB          P1 = script type (0x00 = BIP84 / p2wpkh),
///                          data = optional derivation path override (UTF-8,
///                          e.g. "m/84'/0'/0'"). Empty data = card default.
///                          Response payload = 4-byte master fingerprint +
///                          UTF-8 encoded extended public key string.
/// 0xD0  SIGN_PSBT         chained command, data = UTF-8 bytes of the
///                          base64-encoded PSBT string, split into
///                          <= kMaxChunkSize chunks (same base64 PSBT format
///                          the app already exchanges via QR). The applet
///                          buffers chunks until the final (non-chained)
///                          block, then parses + signs. May require on-card
///                          user confirmation (button/biometric) before
///                          responding. Response payload = UTF-8 bytes of
///                          the resulting base64-encoded (partially-)signed
///                          PSBT string.
/// 0xC4  GET_STATUS        no data. Response payload = 1-byte protocol
///                          version + 1-byte seed-initialized flag + 1-byte
///                          PIN-set flag + 1-byte PIN tries remaining.
/// 0xC6  SET_PIN            data = new PIN (4-8 bytes). If no PIN is set yet,
///                          this sets it directly; if a PIN already exists,
///                          the session must already be PIN-verified (change
///                          PIN) or this fails with SW=6982.
/// 0xC8  VERIFY_PIN         data = PIN bytes. On success the session is
///                          PIN-verified until the card is deselected/
///                          power-cycled (i.e. until the next tap). On
///                          failure returns SW=63CX where X = tries
///                          remaining.
///
/// ─────────────────────────────────────────────────────────────────────────
/// Status Words (SW1 SW2)
/// ─────────────────────────────────────────────────────────────────────────
/// 0x9000       success, no more data
/// 0x61XX       success, XX more bytes available via GET_RESPONSE
/// 0x6982       security status not satisfied (e.g. user declined / did not
///              confirm the signing request on the card itself)
/// 0x6985       conditions of use not satisfied (e.g. PSBT has no input this
///              card's key can sign)
/// 0x6A80       incorrect data (malformed PSBT / bad derivation path)
/// 0x6D00       instruction not supported (applet / protocol version
///              mismatch)
/// other        treated as a generic card error
library;

import 'dart:typed_data';

/// Applet AID: 0xF0 + ASCII "COCONUT".
final Uint8List kNfcCardAid = Uint8List.fromList([0xF0, 0x43, 0x4F, 0x43, 0x4F, 0x4E, 0x55, 0x54]);

class NfcCla {
  /// Standard ISO 7816-4 interindustry class, used only for SELECT.
  static const int iso = 0x00;

  /// Proprietary command, last (or only) block of a chain.
  static const int single = 0x80;

  /// Proprietary command, more blocks follow (command chaining).
  static const int chained = 0x90;
}

class NfcIns {
  static const int select = 0xA4;
  static const int getResponse = 0xC0;
  static const int getXpub = 0xC2;
  static const int signPsbt = 0xD0;
  static const int getStatus = 0xC4;
  static const int setPin = 0xC6;
  static const int verifyPin = 0xC8;
}

/// Maximum payload bytes carried in a single command APDU's data field.
/// Kept comfortably under the 255-byte short-APDU limit to leave room for
/// the 5-byte header, regardless of whether the reader/card ends up
/// negotiating extended-length APDUs.
const int kNfcMaxChunkSize = 200;

/// Result of a single APDU exchange, normalized across the Android
/// (IsoDep.transceive, trailing SW1SW2) and iOS (Iso7816.sendCommandRaw,
/// separate SW1/SW2 fields) transports.
class ApduResponse {
  final Uint8List payload;
  final int sw1;
  final int sw2;

  const ApduResponse({required this.payload, required this.sw1, required this.sw2});

  int get statusWord => (sw1 << 8) | sw2;

  bool get isSuccess => statusWord == 0x9000;

  bool get hasMoreData => sw1 == 0x61;

  /// Number of additional bytes ready to be retrieved via GET_RESPONSE.
  int get moreDataLength => sw2;

  /// True for SW=63CX (wrong PIN, X tries remaining).
  bool get isWrongPin => sw1 == 0x63 && (sw2 & 0xF0) == 0xC0;

  /// Only meaningful when [isWrongPin] is true.
  int get pinTriesRemaining => sw2 & 0x0F;

  /// True when the card has never had a PIN set (needs the setup flow).
  bool get isPinNotSet => statusWord == 0x6983;

  String describeError() {
    if (isWrongPin) {
      return 'PIN이 올바르지 않습니다. (남은 시도: $pinTriesRemaining회)';
    }
    if (isPinNotSet) {
      return '이 카드는 PIN이 설정되어 있지 않습니다.';
    }
    switch (statusWord) {
      case 0x6982:
        return 'PIN 인증이 필요합니다.';
      case 0x6985:
        return '이 카드의 키로 서명할 수 없는 트랜잭션입니다.';
      case 0x6A80:
        return '잘못된 데이터입니다.';
      case 0x6D00:
        return '지원하지 않는 명령입니다. 카드/앱 버전을 확인하세요.';
      default:
        return '카드 오류 (SW=${statusWord.toRadixString(16).padLeft(4, '0')})';
    }
  }
}

/// Builds a raw command APDU: CLA INS P1 P2 Lc Data [Le].
Uint8List buildApduCommand({
  required int cla,
  required int ins,
  int p1 = 0x00,
  int p2 = 0x00,
  Uint8List? data,
  int? le,
}) {
  final builder = BytesBuilder();
  builder.addByte(cla);
  builder.addByte(ins);
  builder.addByte(p1);
  builder.addByte(p2);

  if (data != null && data.isNotEmpty) {
    if (data.length > 255) {
      throw ArgumentError('APDU data field exceeds 255 bytes; caller must chunk it first.');
    }
    builder.addByte(data.length);
    builder.add(data);
  }

  if (le != null) {
    builder.addByte(le);
  }

  return builder.toBytes();
}

/// Splits [data] into chunks of at most [kNfcMaxChunkSize] bytes.
/// Returns an empty-chunk single-element list if [data] is empty, so the
/// caller can still send a zero-length final command.
List<Uint8List> chunkData(Uint8List data, {int chunkSize = kNfcMaxChunkSize}) {
  if (data.isEmpty) return [Uint8List(0)];
  final chunks = <Uint8List>[];
  for (var offset = 0; offset < data.length; offset += chunkSize) {
    final end = (offset + chunkSize < data.length) ? offset + chunkSize : data.length;
    chunks.add(Uint8List.sublistView(data, offset, end));
  }
  return chunks;
}
