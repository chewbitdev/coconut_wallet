import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:nfc_manager/nfc_manager.dart';

import 'nfc_card_exception.dart';
import 'nfc_protocol.dart';
import 'nfc_transport.dart';

class NfcCardWalletInfo {
  final String masterFingerprint;
  final String extendedPublicKey;

  const NfcCardWalletInfo({required this.masterFingerprint, required this.extendedPublicKey});
}

class NfcCardStatus {
  final bool seedInitialized;
  final bool pinSet;
  final int pinTriesRemaining;

  const NfcCardStatus({
    required this.seedInitialized,
    required this.pinSet,
    required this.pinTriesRemaining,
  });
}

/// High-level API for talking to a Coconut NFC signing card/ring.
/// See [nfc_protocol.dart] for the wire protocol this implements.
class NfcCardService {
  Future<bool> isAvailable() {
    return NfcManager.instance.isAvailable();
  }

  /// Taps the card, reads whether a PIN has been set on it yet. Used to
  /// decide whether to route the user into the initial PIN-setup flow.
  Future<NfcCardStatus> checkStatus() async {
    return _withSession<NfcCardStatus>(alertMessage: '카드를 스마트폰 뒷면에 태그해주세요', (transport) async {
      await _selectApplet(transport);
      final response = await _transceive(
        transport,
        buildApduCommand(cla: NfcCla.single, ins: NfcIns.getStatus, le: 0x00),
      );
      if (!response.isSuccess || response.payload.length < 4) {
        throw NfcCardException(response.describeError());
      }
      final p = response.payload;
      return NfcCardStatus(seedInitialized: p[1] != 0, pinSet: p[2] != 0, pinTriesRemaining: p[3]);
    });
  }

  /// Taps the card, sets its PIN. Only succeeds if no PIN has been set yet
  /// (initial setup) — call this from the dedicated card-setup screen.
  Future<void> setPin(String pin) async {
    return _withSession<void>(alertMessage: '카드를 스마트폰 뒷면에 태그해주세요', (transport) async {
      await _selectApplet(transport);
      final response = await _transceive(
        transport,
        buildApduCommand(
          cla: NfcCla.single,
          ins: NfcIns.setPin,
          data: Uint8List.fromList(utf8.encode(pin)),
        ),
      );
      if (!response.isSuccess) {
        throw NfcCardException(response.describeError());
      }
    });
  }

  /// Sends VERIFY_PIN right after SELECT. Throws [NfcCardException] with
  /// [ApduResponse.isWrongPin]-derived messaging on a wrong PIN.
  Future<void> _verifyPin(NfcTransport transport, String pin) async {
    final response = await _transceive(
      transport,
      buildApduCommand(
        cla: NfcCla.single,
        ins: NfcIns.verifyPin,
        data: Uint8List.fromList(utf8.encode(pin)),
      ),
    );
    if (response.isPinNotSet) {
      throw const NfcPinNotSetException();
    }
    if (!response.isSuccess) {
      throw NfcCardException(response.describeError());
    }
  }

  /// Taps the card, reads its master fingerprint + extended public key.
  Future<NfcCardWalletInfo> readWalletInfo({required String pin, String? derivationPath}) async {
    return _withSession<NfcCardWalletInfo>(alertMessage: '카드를 스마트폰 뒷면에 태그해주세요', (transport) async {
      await _selectApplet(transport);
      await _verifyPin(transport, pin);

      final data =
          derivationPath != null ? Uint8List.fromList(utf8.encode(derivationPath)) : Uint8List(0);
      final response = await _transceive(
        transport,
        buildApduCommand(cla: NfcCla.single, ins: NfcIns.getXpub, data: data, le: 0x00),
      ).timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw const NfcCardException('GET_XPUB 응답 없음 (타임아웃)'),
      );

      final payload = await _collectFullResponse(transport, response).timeout(
        const Duration(seconds: 8),
        onTimeout:
            () => throw const NfcCardException('GET_XPUB 응답 조립 중 타임아웃 (GET_RESPONSE 체이닝 실패)'),
      );

      if (payload.length < 5) {
        throw const NfcCardException('카드에서 올바르지 않은 응답을 받았습니다.');
      }

      final mfp = payload.sublist(0, 4).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final xpub = utf8.decode(payload.sublist(4));

      return NfcCardWalletInfo(masterFingerprint: mfp, extendedPublicKey: xpub);
    });
  }

  /// Taps the card, uploads [psbtBase64] (the same base64 PSBT string the
  /// app already exchanges via QR) via command chaining, and returns the
  /// signed base64 PSBT string the card responds with.
  ///
  /// [onStatus] is called with human-readable progress updates (e.g. while
  /// waiting for the user to confirm the signature on the card itself).
  Future<String> signPsbt(
    String psbtBase64, {
    required String pin,
    void Function(String status)? onStatus,
  }) async {
    return _withSession<String>(alertMessage: '카드를 스마트폰 뒷면에 태그하고 유지해주세요', (transport) async {
      await _selectApplet(transport);
      await _verifyPin(transport, pin);

      onStatus?.call('트랜잭션 전송 중...');
      final chunks = chunkData(Uint8List.fromList(utf8.encode(psbtBase64)));
      ApduResponse? lastResponse;
      for (var i = 0; i < chunks.length; i++) {
        final isLast = i == chunks.length - 1;
        lastResponse = await _transceive(
          transport,
          buildApduCommand(
            cla: isLast ? NfcCla.single : NfcCla.chained,
            ins: NfcIns.signPsbt,
            data: chunks[i],
            le: isLast ? 0x00 : null,
          ),
        );

        if (!isLast && !lastResponse.isSuccess) {
          throw NfcCardException(lastResponse.describeError());
        }
      }

      onStatus?.call('카드에서 서명 대기 중... (카드를 계속 태그해주세요)');
      final signedBytes = await _collectFullResponse(transport, lastResponse!);
      return utf8.decode(signedBytes);
    });
  }

  Future<void> _selectApplet(NfcTransport transport) async {
    final response = await _transceive(
      transport,
      buildApduCommand(cla: NfcCla.iso, ins: NfcIns.select, p1: 0x04, data: kNfcCardAid, le: 0x00),
    ).timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw const NfcCardException('SELECT 응답 없음 (타임아웃, applet 미설치 또는 통신 실패)'),
    );
    if (!response.isSuccess && !response.hasMoreData) {
      throw NfcCardException('NFC 카드를 찾았지만 인식할 수 없습니다. (${response.describeError()})');
    }
  }

  /// Follows the SW=61XX / GET_RESPONSE chain until the final block
  /// (SW=9000) and concatenates every chunk's payload.
  Future<Uint8List> _collectFullResponse(NfcTransport transport, ApduResponse first) async {
    if (!first.isSuccess && !first.hasMoreData) {
      throw NfcCardException(first.describeError());
    }

    final builder = BytesBuilder();
    builder.add(first.payload);

    var current = first;
    while (current.hasMoreData) {
      current = await _transceive(
        transport,
        buildApduCommand(cla: NfcCla.iso, ins: NfcIns.getResponse, le: current.moreDataLength),
      );
      if (!current.isSuccess && !current.hasMoreData) {
        throw NfcCardException(current.describeError());
      }
      builder.add(current.payload);
    }

    return builder.toBytes();
  }

  /// Wraps [NfcTransport.transceive] with a couple of quick retries.
  ///
  /// A momentary RF hiccup (the phone shifting slightly against the card
  /// mid-exchange) surfaces as a raw platform/transport exception *before*
  /// an [ApduResponse] is even produced — not as an error status word. Those
  /// are usually recoverable within the same tap if the tag is still in the
  /// field, so retry a couple of times with a short backoff before giving
  /// up. A response the card actually answered (including error status
  /// words like wrong PIN) is never retried here — only transport-level
  /// failures are.
  Future<ApduResponse> _transceive(
    NfcTransport transport,
    Uint8List command, {
    int retries = 2,
  }) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await transport.transceive(command);
      } catch (e) {
        if (attempt >= retries) {
          throw NfcCardException('카드와 통신이 불안정합니다. 카드를 움직이지 말고 다시 시도해주세요. ($e)');
        }
        await Future.delayed(Duration(milliseconds: 150 * (attempt + 1)));
      }
    }
  }

  Future<T> _withSession<T>(
    Future<T> Function(NfcTransport transport) action, {
    required String alertMessage,
  }) async {
    final completer = Completer<T>();

    await NfcManager.instance.startSession(
      pollingOptions: {NfcPollingOption.iso14443},
      alertMessage: alertMessage,
      onDiscovered: (tag) async {
        try {
          final transport = NfcTransport.from(tag);
          if (transport == null) {
            throw const NfcCardException('지원하지 않는 NFC 카드입니다.');
          }
          final result = await action(transport);
          await NfcManager.instance.stopSession(alertMessage: '완료되었습니다');
          if (!completer.isCompleted) completer.complete(result);
        } catch (e) {
          await NfcManager.instance.stopSession(
            errorMessage: e is NfcCardException ? e.message : '카드 처리 중 오류가 발생했습니다',
          );
          if (!completer.isCompleted) completer.completeError(e);
        }
      },
      onError: (error) async {
        if (!completer.isCompleted) {
          completer.completeError(NfcCardException(error.message));
        }
      },
    );

    return completer.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        unawaited(NfcManager.instance.stopSession(errorMessage: '태그를 감지하지 못했습니다'));
        throw const NfcCardException('90초 동안 카드가 감지되지 않았습니다. 카드 위치를 조정해 다시 시도해주세요.');
      },
    );
  }
}
