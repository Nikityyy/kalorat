import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../theme/app_typography.dart';
import '../../theme/app_colors.dart';
import '../../extensions/l10n_extension.dart';
import '../../widgets/inputs/action_button.dart';
import '../../services/services.dart';
import '../../widgets/common/adaptive.dart';

class ApiKeyStep extends StatefulWidget {
  final Function(String) onNext;

  /// Without a key, barcodes and typed values still work.
  final VoidCallback onSkip;
  final String language;
  final String? initialValue;

  const ApiKeyStep({
    super.key,
    required this.onNext,
    required this.onSkip,
    required this.language,
    this.initialValue,
  });

  @override
  State<ApiKeyStep> createState() => _ApiKeyStepState();
}

class _ApiKeyStepState extends State<ApiKeyStep> {
  late TextEditingController _controller;
  bool _isValidating = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (!mounted || text == null || text.isEmpty) return;
    setState(() {
      _controller.text = text;
      _errorMessage = null;
    });
  }

  Future<void> _validateAndProceed() async {
    final key = _controller.text.trim();
    if (key.isEmpty) {
      setState(() => _errorMessage = context.l10n.enterApiKeyError);
      return;
    }

    setState(() {
      _isValidating = true;
      _errorMessage = null;
    });

    final status = await GeminiService(apiKey: key).validateApiKey(key);

    if (mounted) {
      setState(() => _isValidating = false);
      switch (status) {
        case ApiKeyStatus.valid:
          widget.onNext(key);
        case ApiKeyStatus.invalid:
          setState(() => _errorMessage = context.l10n.invalidApiKeyError);
        case ApiKeyStatus.unreachable:
          setState(() => _errorMessage = context.l10n.apiKeyUnreachable);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 24),
          Text(l10n.aiConfigure, style: AppTypography.displayMedium),
          const SizedBox(height: 16),

          Text.rich(
            TextSpan(
              style: AppTypography.bodyMedium,
              children: [
                TextSpan(text: l10n.goTo),
                TextSpan(
                  text: 'Google AI Studio',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.bold,
                    decoration: TextDecoration.underline,
                  ),
                  recognizer: TapGestureRecognizer()
                    ..onTap = () => launchUrl(
                      Uri.parse('https://ai.dev/apikey/'),
                      mode: LaunchMode.externalApplication,
                    ),
                ),
                TextSpan(text: l10n.createKeyInstruction),
              ],
            ),
          ),

          const SizedBox(height: 48),

          TextField(
            controller: _controller,
            magnifierConfiguration: fieldMagnifier,
            style: AppTypography.displayMedium.copyWith(fontSize: 18),
            obscureText: true,
            decoration: InputDecoration(
              hintText: 'API Key',
              hintStyle: AppTypography.displayMedium.copyWith(
                fontSize: 18,
                color: AppColors.text.withValues(alpha: 0.3),
              ),
              errorText: _errorMessage,
              errorMaxLines: 2,
              suffixIcon: IconButton(
                onPressed: _paste,
                tooltip: MaterialLocalizations.of(context).pasteButtonLabel,
                icon: Icon(Icons.content_paste, color: AppColors.ink2),
              ),
              border: UnderlineInputBorder(
                borderSide: BorderSide(color: AppColors.border, width: 2),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: AppColors.primary, width: 2),
              ),
            ),
          ),

          const Spacer(),
          ActionButton(
            text: l10n.validateAndContinue,
            isLoading: _isValidating,
            onPressed: _validateAndProceed,
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: _isValidating ? null : widget.onSkip,
              child: Text(
                l10n.skipForNow,
                style: AppTypography.body.copyWith(color: AppColors.ink2),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
