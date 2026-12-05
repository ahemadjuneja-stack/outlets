import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_theme.dart';
import '../data/pin_service.dart';
import '../state/auth_provider.dart';

/// Protects Settings, Godown and Orders with the local 4-digit PIN.
///
/// - No PIN yet: the vendor creates one (twice) and continues.
/// - PIN set: a big 4-digit unlock screen.
/// - Unlocked once per app run: every protected area opens without
///   asking again (a fresh launch asks again).
class PinGate extends StatefulWidget {
  final Widget child;
  final String title;
  const PinGate({super.key, required this.child, this.title = 'PIN'});

  @override
  State<PinGate> createState() => _PinGateState();
}

class _PinGateState extends State<PinGate> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final pin = _pin.text.trim();
    if (!PinService.I.isValidPin(pin)) {
      setState(() => _error = '4 digit ka PIN daalo');
      return;
    }
    if (pin != _confirm.text.trim()) {
      setState(() => _error = 'Dono PIN same nahi hain - dobara daalo');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await PinService.I.setPin(pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _error = 'PIN save nahi hua - dobara try karo';
    });
  }

  Future<void> _unlock() async {
    final pin = _pin.text.trim();
    if (pin.length != 4) {
      setState(() => _error = '4 digit ka PIN daalo');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await PinService.I.verify(pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error = 'Galat PIN - dobara try karo';
        _pin.clear();
      }
    });
  }

  Future<void> _forgot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN bhool gaye?'),
        content: const Text(
          'PIN reset karne ke liye app se sign out karna padega. '
          'Google se dobara sign in karo, phir naya PIN set kar sakte ho.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await PinService.I.clearPin();
    if (mounted) await context.read<AuthProvider>().signOut();
  }

  Widget _pinField({
    required TextEditingController controller,
    required String label,
    required VoidCallback onSubmitted,
  }) {
    return TextField(
      controller: controller,
      autofocus: true,
      enabled: !_busy,
      obscureText: true,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      maxLength: 4,
      style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 12),
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      onSubmitted: (_) => onSubmitted(),
      decoration: InputDecoration(
        labelText: label,
        counterText: '',
        errorText: _error,
        prefixIcon: const Icon(Icons.lock_outline, size: 26),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: PinService.I,
      builder: (context, _) {
        if (!PinService.I.hasPin) return _setup();
        if (PinService.I.isUnlocked) return widget.child;
        return _unlockView();
      },
    );
  }

  Widget _setup() {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: Text('${widget.title} PIN set karo')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.lock_outline, size: 64, color: AppColors.accent),
                const SizedBox(height: 18),
                const Text(
                  '4 digit PIN banao',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Yeh PIN Settings, Godown aur Orders kholne ke liye lagega. '
                  'Sirf tumhare phone me save hota hai (hashed).',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.45),
                ),
                const SizedBox(height: 24),
                _pinField(
                  controller: _pin,
                  label: 'Naya 4-digit PIN',
                  onSubmitted: _create,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _confirm,
                  enabled: !_busy,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  maxLength: 4,
                  style: const TextStyle(
                      fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 12),
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  onSubmitted: (_) => _create(),
                  decoration: const InputDecoration(
                    labelText: 'Wahi PIN dobara daalo',
                    counterText: '',
                    prefixIcon: Icon(Icons.lock_outline, size: 26),
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: _busy ? null : _create,
                  child: _busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('PIN Save karo'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _unlockView() {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: Text('${widget.title} - PIN daalo')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.lock_outline, size: 64, color: AppColors.accent),
                const SizedBox(height: 18),
                const Text(
                  'PIN daalo',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 20),
                _pinField(
                  controller: _pin,
                  label: '4-digit PIN',
                  onSubmitted: _unlock,
                ),
                const SizedBox(height: 22),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: _busy ? null : _unlock,
                  child: _busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                              color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('Unlock karo'),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: _busy ? null : _forgot,
                  child: const Text(
                    'PIN bhool gaye?',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the change/remove PIN sheet from Settings. Returns true when the
/// PIN was changed or removed.
Future<bool> showChangePinDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => const _ChangePinDialog(),
  );
  return result == true;
}

class _ChangePinDialog extends StatefulWidget {
  const _ChangePinDialog();

  @override
  State<_ChangePinDialog> createState() => _ChangePinDialogState();
}

class _ChangePinDialogState extends State<_ChangePinDialog> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final oldPin = _old.text.trim();
    final newPin = _new.text.trim();
    if (!PinService.I.isValidPin(newPin)) {
      setState(() => _error = 'Naya PIN 4 digit ka hona chahiye');
      return;
    }
    if (newPin != _confirm.text.trim()) {
      setState(() => _error = 'Naya PIN dono jagah same likho');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (PinService.I.hasPin && !await PinService.I.verify(oldPin)) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Purana PIN galat hai';
      });
      return;
    }
    final ok = await PinService.I.setPin(newPin);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = 'PIN save nahi hua - dobara try karo';
      });
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN hatao?'),
        content: const Text('Settings, Godown aur Orders bina PIN ke khulenge.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hatao'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await PinService.I.clearPin();
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final hasPin = PinService.I.hasPin;
    return AlertDialog(
      title: Text(hasPin ? 'PIN badlo' : 'PIN set karo'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasPin) ...[
              TextField(
                controller: _old,
                enabled: !_busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                decoration: const InputDecoration(labelText: 'Purana PIN', counterText: ''),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _new,
              enabled: !_busy,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: const InputDecoration(labelText: 'Naya 4-digit PIN', counterText: ''),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _confirm,
              enabled: !_busy,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: const InputDecoration(labelText: 'Naya PIN dobara', counterText: ''),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13.5)),
            ],
          ],
        ),
      ),
      actions: [
        if (hasPin)
          TextButton(
            onPressed: _busy ? null : _remove,
            child: const Text('PIN hatao', style: TextStyle(color: AppColors.danger)),
          ),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save'),
        ),
      ],
    );
  }
}
