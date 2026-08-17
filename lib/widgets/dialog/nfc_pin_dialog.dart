import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Prompts the user for the NFC signing card's PIN (4-8 digits).
///
/// When [isSetup] is true, asks for the PIN twice and only returns a value
/// once both entries match, for the initial card-setup flow.
class NfcPinDialog {
  static Future<String?> show(BuildContext context, {bool isSetup = false}) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (context) => _NfcPinDialogContent(isSetup: isSetup),
    );
  }
}

class _NfcPinDialogContent extends StatefulWidget {
  final bool isSetup;
  const _NfcPinDialogContent({required this.isSetup});

  @override
  State<_NfcPinDialogContent> createState() => _NfcPinDialogContentState();
}

class _NfcPinDialogContentState extends State<_NfcPinDialogContent> {
  final _pinController = TextEditingController();
  final _confirmController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _pinController.text;
    if (pin.length < 4 || pin.length > 8) {
      setState(() => _error = 'PIN은 4~8자리 숫자여야 합니다.');
      return;
    }
    if (widget.isSetup && pin != _confirmController.text) {
      setState(() => _error = '입력한 PIN이 서로 다릅니다.');
      return;
    }
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: CoconutColors.black,
      title: Text(
        widget.isSetup ? '카드 PIN 설정' : 'PIN 입력',
        style: CoconutTypography.body1_16_Bold.copyWith(color: CoconutColors.white),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.isSetup)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                '카드를 분실/도난당해도 자금이 안전하도록, 서명/지갑 추가 시마다 필요한 PIN을 설정합니다.',
                style: TextStyle(color: CoconutColors.gray400, fontSize: 12),
              ),
            ),
          TextField(
            controller: _pinController,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            style: const TextStyle(color: CoconutColors.white),
            decoration: const InputDecoration(hintText: 'PIN (4~8자리 숫자)'),
          ),
          if (widget.isSetup) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _confirmController,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(8),
              ],
              style: const TextStyle(color: CoconutColors.white),
              decoration: const InputDecoration(hintText: 'PIN 확인'),
              onSubmitted: (_) => _submit(),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: CoconutColors.hotPink, fontSize: 12)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
        TextButton(onPressed: _submit, child: const Text('확인')),
      ],
    );
  }
}
