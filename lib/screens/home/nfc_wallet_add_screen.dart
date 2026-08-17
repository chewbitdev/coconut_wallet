import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_exception.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_service.dart';
import 'package:coconut_wallet/services/wallet_add_service.dart';
import 'package:coconut_wallet/utils/third_party_util.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/button/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/dialog/nfc_pin_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:provider/provider.dart';

/// NFC로 지갑을 추가하는 화면.
/// QR 기반 [WalletAddScannerScreen]과 달리 카메라 대신 NFC 태그 한 번으로
/// xpub + master fingerprint를 읽어와 바로 지갑을 추가합니다.
class NfcWalletAddScreen extends StatefulWidget {
  final Function(ResultOfSyncFromVault)? onNewWalletAdded;

  const NfcWalletAddScreen({super.key, this.onNewWalletAdded});

  @override
  State<NfcWalletAddScreen> createState() => _NfcWalletAddScreenState();
}

class _NfcWalletAddScreenState extends State<NfcWalletAddScreen> {
  final NfcCardService _nfcCardService = NfcCardService();
  final WalletAddService _walletAddService = WalletAddService();

  bool _isProcessing = false;
  String? _errorMessage;

  Future<void> _startTagging() async {
    if (_isProcessing) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final isAvailable = await _nfcCardService.isAvailable();
      if (!isAvailable) {
        throw const NfcCardException('NFC를 사용할 수 없습니다. 기기의 NFC 지원 여부와 설정을 확인해주세요.');
      }

      // First tap: just check whether this card has a PIN set yet, so we
      // never waste a real PIN attempt guessing on a card we don't recognize.
      final status = await _nfcCardService.checkStatus();
      if (!status.pinSet) {
        if (!mounted) return;
        final didSetUp = await Navigator.pushNamed(context, '/nfc-card-setup');
        if (didSetUp == true && mounted) {
          setState(() => _errorMessage = 'PIN 설정이 완료되었습니다. 다시 태그해주세요.');
        }
        return;
      }

      if (!mounted) return;
      final pin = await NfcPinDialog.show(context);
      if (pin == null) return;

      // Second tap: PIN-verified read.
      final walletInfo = await _nfcCardService.readWalletInfo(pin: pin);
      if (!mounted) return;

      final walletProvider = context.read<WalletProvider>();
      final name = getNextThirdPartyWalletName(
        WalletImportSource.nfcCard,
        walletProvider.walletItemList.map((e) => e.name).toList(),
      );
      final wallet = _walletAddService.createExtendedPublicKeyWallet(
        walletInfo.extendedPublicKey,
        name,
        walletInfo.masterFingerprint,
        walletImportSource: WalletImportSource.nfcCard,
      );
      final result = await walletProvider.syncFromThirdParty(wallet);
      if (!mounted) return;
      await _handleAddWalletResult(result);
    } catch (e) {
      vibrateLightDouble();
      setState(() {
        _errorMessage = e is NfcCardException ? e.message : '지갑 추가에 실패했습니다: $e';
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleAddWalletResult(ResultOfSyncFromVault result) async {
    switch (result.result) {
      case WalletSyncResult.newWalletAdded:
        widget.onNewWalletAdded?.call(result);
        if (mounted) {
          Navigator.pushReplacementNamed(
            context,
            '/wallet-detail',
            arguments: {'id': result.walletId, 'entryPoint': 'nfcWalletAdd'},
          );
        }
        break;
      case WalletSyncResult.existingWalletUpdated:
        if (mounted) Navigator.pop(context, result);
        break;
      case WalletSyncResult.existingWalletNoUpdate:
        setState(() => _errorMessage = '이미 추가된 지갑이며 변경 사항이 없습니다.');
        break;
      case WalletSyncResult.existingName:
        setState(() => _errorMessage = '같은 이름을 가진 지갑이 있습니다. 이름을 변경한 후 다시 시도해주세요.');
        break;
      case WalletSyncResult.existingWalletUpdateImpossible:
        setState(() => _errorMessage = '이미 다른 방식으로 추가된 지갑입니다.');
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CoconutColors.black,
      appBar: CoconutAppBar.build(title: t.wallet_add_scanner_screen.nfc_card, context: context),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              const Spacer(),
              SvgPicture.asset(
                'assets/svg/nfc-card.svg',
                width: 96,
                height: 96,
                colorFilter: ColorFilter.mode(
                  _isProcessing ? CoconutColors.primary : CoconutColors.white,
                  BlendMode.srcIn,
                ),
              ),
              CoconutLayout.spacing_600h,
              Text(
                _isProcessing ? '카드를 스마트폰 뒷면에 태그해주세요' : 'NFC 카드/링을 스마트폰 뒷면에\n가까이 대주세요',
                textAlign: TextAlign.center,
                style: CoconutTypography.body1_16,
              ),
              if (_errorMessage != null) ...[
                CoconutLayout.spacing_400h,
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: CoconutTypography.body2_14.copyWith(color: CoconutColors.hotPink),
                ),
              ],
              const Spacer(),
            ],
          ),
        ),
      ),
      bottomNavigationBar: FixedBottomButton(
        onButtonClicked: _startTagging,
        text: _isProcessing ? '연결 중...' : '태그하여 지갑 추가',
        isActive: !_isProcessing,
      ),
    );
  }
}
