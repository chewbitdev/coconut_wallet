import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_exception.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_service.dart';
import 'package:coconut_wallet/widgets/button/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/dialog/nfc_pin_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';

/// One-time setup screen for a brand-new NFC signing card: creates the PIN
/// required for every later GET_XPUB/SIGN_PSBT operation on that card.
class NfcCardSetupScreen extends StatefulWidget {
  const NfcCardSetupScreen({super.key});

  @override
  State<NfcCardSetupScreen> createState() => _NfcCardSetupScreenState();
}

class _NfcCardSetupScreenState extends State<NfcCardSetupScreen> {
  final NfcCardService _nfcCardService = NfcCardService();

  bool _isProcessing = false;
  String? _errorMessage;

  Future<void> _startSetup() async {
    if (_isProcessing) return;

    final pin = await NfcPinDialog.show(context, isSetup: true);
    if (pin == null || !mounted) return;

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      await _nfcCardService.setPin(pin);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _errorMessage = e is NfcCardException ? e.message : 'PIN 설정에 실패했습니다: $e';
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CoconutColors.black,
      appBar: CoconutAppBar.build(title: '카드 초기 설정', context: context),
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
              const Text(
                '처음 사용하는 카드입니다.\nPIN을 설정한 후 태그해주세요.',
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
        onButtonClicked: _startSetup,
        text: _isProcessing ? '설정 중...' : 'PIN 설정하고 태그하기',
        isActive: !_isProcessing,
      ),
    );
  }
}
