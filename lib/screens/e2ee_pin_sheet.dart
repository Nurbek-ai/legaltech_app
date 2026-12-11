import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/e2ee_service.dart';

// ============================================================================
// YAN360 E2EEv2 6-Digit Recovery PIN Setup, Restore & Safety Number Sheets
// Place at: lib/screens/e2ee_pin_sheet.dart
// ============================================================================

/// Opens a clean modal sheet to create or update the user's 6-digit recovery PIN
/// (encrypts the device's X25519 private key via PBKDF2-HMAC-SHA256 + AES-256-GCM).
Future<bool> showE2eePinSetupSheet(BuildContext context) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _E2eePinSetupSheet(),
  );
  return res == true;
}

/// Opens a modal sheet on a new device / reinstall to unlock the user's cloud
/// encrypted X25519 private key with their 6-digit recovery PIN.
Future<bool> showE2eePinRestoreSheet(BuildContext context) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (_) => const _E2eePinRestoreSheet(),
  );
  return res == true;
}

/// Displays the room's E2EEv2 encryption status & verifiable Safety Number.
Future<void> showE2eeSafetySheet(
  BuildContext context, {
  required String peerName,
  required String peerUserId,
  required String roomKey,
}) async {
  final isV2 = E2eeService.instance.hasRoomV2Key(roomKey);
  final safetyNumber = isV2
      ? await E2eeService.instance.getRoomSafetyNumber(peerUserId)
      : null;
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isV2
                      ? const Color(0xFFF0FDF4)
                      : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  CupertinoIcons.lock_shield_fill,
                  color: isV2
                      ? const Color(0xFF15803D)
                      : const Color(0xFFD97706),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      isV2
                          ? 'Zero-Knowledge E2EEv2 faol'
                          : 'Eski shifrlash rejimi (E2EEv1)',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      isV2
                          ? 'X25519 + ChaCha20-Poly1305 • Advokatlik siri himoyalangan'
                          : '$peerName ilovani yangilagach E2EEv2 avtomatik yoqiladi',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (safetyNumber != null) ...<Widget>[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Xavfsizlik kodi (Safety Number)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    safetyNumber,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF142D50),
                      letterSpacing: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          ValueListenableBuilder<E2eeBootstrapStatus>(
            valueListenable: E2eeService.instance.status,
            builder: (_, st, __) {
              final backedUp = st == E2eeBootstrapStatus.readyWithBackup;
              return ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF142D50),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await showE2eePinSetupSheet(context);
                },
                icon: Icon(
                  backedUp
                      ? CupertinoIcons.checkmark_shield
                      : CupertinoIcons.cloud_upload,
                  size: 18,
                ),
                label: Text(
                  backedUp
                      ? '6 raqamli tiklash PIN-kodini yangilash'
                      : '6 raqamli tiklash PIN-kodini o‘rnatish',
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _E2eePinSetupSheet extends StatefulWidget {
  const _E2eePinSetupSheet();

  @override
  State<_E2eePinSetupSheet> createState() => _E2eePinSetupSheetState();
}

class _E2eePinSetupSheetState extends State<_E2eePinSetupSheet> {
  final TextEditingController _pin1 = TextEditingController();
  final TextEditingController _pin2 = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pin1.dispose();
    _pin2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final p1 = _pin1.text.trim();
    final p2 = _pin2.text.trim();
    if (!E2eeService.isValidSixDigitPin(p1)) {
      setState(() => _error = 'Aniq 6 ta raqam kiriting.');
      return;
    }
    if (E2eeService.isWeakPin(p1)) {
      setState(() => _error = 'Juda oddiy PIN (masalan 123456). Boshqa kod tanlang.');
      return;
    }
    if (p1 != p2) {
      setState(() => _error = 'PIN-kodlar bir-biriga mos kelmadi.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await E2eeService.instance.createPinBackup(p1);
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      setState(() => _error = err);
    } else {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Shifrlash kalitingiz 6 raqamli PIN bilan xavfsiz saqlandi.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '6 raqamli tiklash PIN-kodini o‘rnating',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Telefonni almashtirsangiz yoki ilovani qayta o‘rnatsangiz, ushbu PIN orqali shifrlangan yozishmalaringizni tiklaysiz. PIN-kodni YAN360 ham ko‘ra olmaydi.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _pin1,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            decoration: InputDecoration(
              labelText: '6 raqamli PIN-kod',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pin2,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            decoration: InputDecoration(
              labelText: 'PIN-kodni tasdiqlang',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(
                color: Color(0xFFDC2626),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _saving ? null : _submit,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('PIN-kodni saqlash'),
          ),
        ],
      ),
    );
  }
}

class _E2eePinRestoreSheet extends StatefulWidget {
  const _E2eePinRestoreSheet();

  @override
  State<_E2eePinRestoreSheet> createState() => _E2eePinRestoreSheetState();
}

class _E2eePinRestoreSheetState extends State<_E2eePinRestoreSheet> {
  final TextEditingController _pin = TextEditingController();
  bool _restoring = false;
  int _failedAttempts = 0;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    if (_failedAttempts >= 5) {
      setState(() => _error = 'Juda ko‘p noto‘g‘ri urinish. Bir oz kuting yoki yangi kalit yarating.');
      return;
    }
    final code = _pin.text.trim();
    if (!E2eeService.isValidSixDigitPin(code)) {
      setState(() => _error = '6 raqamli PIN-kodni to‘liq kiriting.');
      return;
    }
    setState(() {
      _restoring = true;
      _error = null;
    });
    final err = await E2eeService.instance.restoreFromPinBackup(code);
    if (!mounted) return;
    setState(() => _restoring = false);
    if (err != null) {
      setState(() {
        _failedAttempts++;
        _error = err;
      });
    } else {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Shifrlash kalitingiz muvaffaqiyatli tiklandi.'),
        ),
      );
    }
  }

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yangi kalit yaratilsinmi?'),
        content: const Text(
          'PIN-kodni unutgan bo‘lsangiz, yangi shifrlash kaliti yaratiladi. Eski E2EEv2 xabarlar va fayllarni o‘qib bo‘lmaydi, lekin yangi yozishmalar to‘liq himoyalanadi.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Bekor qilish'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
            ),
            child: const Text('Yangi kalit yaratish'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _restoring = true);
      await E2eeService.instance.resetIdentityKeys();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Shifrlangan yozishmalarni tiklash',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Avval o‘rnatgan 6 raqamli PIN-kodingizni kiriting. Bu sizning xususiy kalitingizni ushbu qurilmada ochadi.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _pin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            decoration: InputDecoration(
              labelText: '6 raqamli tiklash PIN-kodi',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(
                color: Color(0xFFDC2626),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF142D50),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _restoring ? null : _restore,
            child: _restoring
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Kalitni tiklash'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _restoring ? null : _confirmReset,
            child: const Text(
              'PIN-kodni unutdim (Yangi kalit yaratish)',
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}