import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/signed_psbt_scanner_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_exception.dart';
import 'package:coconut_wallet/services/nfc/nfc_card_service.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/button/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/dialog/nfc_pin_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:provider/provider.dart';

/// QR 기반 [SignedPsbtScannerScreen]과 동일한 검증/브로드캐스팅 흐름을 사용하되,
/// 서명 전달 수단만 카메라 스캔 대신 NFC 태그로 대체한 화면.
class NfcPsbtSignScreen extends StatefulWidget {
  const NfcPsbtSignScreen({super.key});

  @override
  State<NfcPsbtSignScreen> createState() => _NfcPsbtSignScreenState();
}

class _NfcPsbtSignScreenState extends State<NfcPsbtSignScreen> {
  final NfcCardService _nfcCardService = NfcCardService();
  late SignedPsbtScannerViewModel _viewModel;

  bool _isProcessing = false;
  String _statusText = 'NFC 카드/링을 스마트폰 뒷면에\n가까이 대주세요';
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _viewModel = SignedPsbtScannerViewModel(
      Provider.of<SendInfoProvider>(context, listen: false),
      Provider.of<WalletProvider>(context, listen: false),
    );
  }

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

      if (!mounted) return;
      final pin = await NfcPinDialog.show(context);
      if (pin == null || !mounted) return;

      final signedPsbtBase64 = await _nfcCardService.signPsbt(
        _viewModel.unsignedPsbtString!,
        pin: pin,
        onStatus: (status) {
          if (mounted) setState(() => _statusText = status);
        },
      );

      final psbt = _viewModel.parseBase64EncodedToPsbt(signedPsbtBase64);

      if (!_viewModel.isSignedPsbtMatchingUnsignedPsbt(psbt)) {
        throw const NfcCardException('서명 결과가 원래 요청한 트랜잭션과 일치하지 않습니다.');
      }

      if (_viewModel.isMultisig) {
        final missingCount = _viewModel.getMissingSignaturesCount(psbt);
        if (missingCount > 0) {
          throw NfcCardException('서명이 $missingCount개 더 필요합니다. 다른 서명 기기로 이어서 서명해주세요.');
        }
      }

      _viewModel.setSignedResult(psbt.serialize());

      if (mounted) {
        Navigator.pushReplacementNamed(context, '/broadcasting');
      }
    } catch (e) {
      vibrateLightDouble();
      setState(() {
        _errorMessage = e is NfcCardException ? e.message : '서명에 실패했습니다: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusText = 'NFC 카드/링을 스마트폰 뒷면에\n가까이 대주세요';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CoconutColors.black,
      appBar: CoconutAppBar.build(title: t.send, context: context),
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
              Text(_statusText, textAlign: TextAlign.center, style: CoconutTypography.body1_16),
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
        text: _isProcessing ? '서명 중...' : '태그하여 서명',
        isActive: !_isProcessing,
      ),
    );
  }
}
