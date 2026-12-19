import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/advocate_calendar_page.dart';
import 'screens/case_progress_stepper_page.dart';
import 'screens/case_folder/case_folder_page.dart';
import 'screens/bosh_sahifa_page.dart';
import 'services/consultation_service.dart';
import 'services/contract_link_service.dart';
import 'screens/e2ee_pin_sheet.dart';
import 'services/e2ee_service.dart';
import 'services/push_notification_service.dart';
import 'screens/profil_page.dart';
import 'screens/services/alimony_claim_page.dart';
import 'services/alimony_claim_document_service.dart';
import 'shared/dashboard_background.dart';
import 'shared/dashboard_navigation.dart';
import 'shared/user_profile.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Supabase Configuration (Europe Region + Strict RLS + E2EE Ready)
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// WebRTC TURN Server Configuration (Served securely via Supabase Edge Function)
// TURN credentials live in Supabase Edge Function Secrets (`TURN_USERNAME` /
// `TURN_CREDENTIAL` or `METERED_TURN_API_URL`) and are fetched at call setup
// via the authenticated `get-turn-credentials` Edge Function.
// ═══════════════════════════════════════════════════════════════════════════


const String kSupabaseUrl = 'https://driqciowlqmvribbpuud.supabase.co';
const String kSupabasePublishableKey =
    'sb_publishable_VRCn93Hc3eKnFxuiaI4faA_ZaYo1Iz0';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: kSupabaseUrl,
      anonKey: kSupabasePublishableKey,
    );
  } catch (_) {
    // Already initialized or offline fallback
  }
  await PushNotificationService.instance.initialize();
  runApp(const YAN360App());
}

/// Formats a +998 phone number into a valid email identifier for pre-Eskiz.uz
/// Supabase Auth (e.g. "+998 91 910 80 28" -> "yan360.998919108028@gmail.com").
String formatPhoneAsDummyEmail(String rawPhone) {
  var digits = rawPhone.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 9) {
    digits = '998$digits';
  }
  return 'yan360.$digits@gmail.com';
}

/// Maps Supabase `public.profiles.role` ('client', 'advocate', 'assistant')
/// to the app's UI `UserRole`.
UserRole mapDbRoleToUserRole(String? dbRole) {
  switch (dbRole?.trim().toLowerCase()) {
    case 'advocate':
    case 'advokat':
      return UserRole.advokat;
    case 'assistant':
    case 'yordamchi':
      return UserRole.yordamchi;
    case 'mijoz':
      return UserRole.mijoz;
    case 'client':
    case 'oddiy':
    default:
      return UserRole.oddiy;
  }
}

final GlobalKey<NavigatorState> yanRootNavigatorKey =
    GlobalKey<NavigatorState>();

class YAN360App extends StatelessWidget {
  const YAN360App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: yanRootNavigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'YAN360',
      theme: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: YanColors.background, // Exact #FEFEFA
        fontFamily: 'Roboto',
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: YanColors.primaryBlue,
          brightness: Brightness.light,
          surface: YanColors.background,
        ),
      ),
      home: const _AppLaunchGate(),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// App-Launch 4-Digit PIN Lock Gate
// Once a user has registered or logged into their account on this phone,
// opening the app asks ONLY for their 4-digit PIN code to enter the app.
// ═══════════════════════════════════════════════════════════════════════════

class _AppLaunchGate extends StatelessWidget {
  const _AppLaunchGate();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserProfileData>(
      valueListenable: userProfile,
      builder: (context, profile, _) {
        Session? activeSession;
        try {
          activeSession = Supabase.instance.client.auth.currentSession;
        } catch (_) {
          activeSession = null;
        }

        if (activeSession != null && profile.hasPinCode) {
          return AppPinLockScreen(profile: profile);
        }
        if (activeSession != null && !profile.hasPinCode) {
          return LocalPhonePinSetupScreen(
            fullName: profile.displayName,
            phoneNumber: profile.phone,
          );
        }
        return const IntroScreen();
      },
    );
  }
}

class AppPinLockScreen extends StatefulWidget {
  const AppPinLockScreen({super.key, required this.profile});

  final UserProfileData profile;

  @override
  State<AppPinLockScreen> createState() => _AppPinLockScreenState();
}

class _AppPinLockScreenState extends State<AppPinLockScreen> {
  static const int _maxPinAttempts = 5;
  String _enteredPin = '';
  bool _hasError = false;
  int _failedAttempts = 0;

  void _onDigitTap(String digit) {
    if (_enteredPin.length >= 4) return;
    setState(() {
      _hasError = false;
      _enteredPin += digit;
    });

    if (_enteredPin.length == 4) {
      final savedPin = widget.profile.pinCode?.trim();
      if (savedPin == null || savedPin.isEmpty) {
        _switchToPasswordLogin();
        return;
      }

      if (savedPin == _enteredPin) {
        _failedAttempts = 0;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const MainDashboard()),
        );
      } else {
        _failedAttempts++;
        if (_failedAttempts >= _maxPinAttempts) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: YanColors.destructiveRed,
              content: Text(
                'PIN-kod 5 marta noto‘g‘ri kiritildi. Xavfsizlik uchun asosiy parol bilan kiring.',
              ),
            ),
          );
          _switchToPasswordLogin();
          return;
        }
        final remaining = _maxPinAttempts - _failedAttempts;
        setState(() {
          _hasError = true;
          _enteredPin = '';
        });
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: YanColors.destructiveRed,
            content: Text(
              'PIN-kod noto‘g‘ri. Qolgan urinishlar: $remaining ta.',
            ),
          ),
        );
      }
    }
  }

  void _onBackspace() {
    if (_enteredPin.isNotEmpty) {
      setState(() {
        _hasError = false;
        _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      });
    }
  }

  Future<void> _switchToPasswordLogin() async {
    try {
      await PushNotificationService.instance.clearCurrentUserToken();
      E2eeService.instance.clearSessionCache();
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
    userProfile.value = userProfile.value.copyWith(clearPinCode: true);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const IntroScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: YanColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DashboardBackground(),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              child: Column(
                children: <Widget>[
                  SizedBox(
                    width: 72,
                    height: 72,
                    child: Image.asset(
                      'assets/logo.png',
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                  const SizedBox(height: 12),
                  LiquidGlassWindow(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: YanColors.lightBlue,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            widget.profile.roleType.shortBadge,
                            style: const TextStyle(
                              color: YanColors.primaryBlue,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          widget.profile.displayName,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Ilovani ochish uchun 4 xonali telefon PIN-kodingizni kiriting',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: YanColors.mutedText,
                            fontSize: 12.6,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List<Widget>.generate(4, (index) {
                            final filled = index < _enteredPin.length;
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              margin: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _hasError
                                    ? YanColors.destructiveRed
                                    : (filled
                                          ? YanColors.primaryBlue
                                          : YanColors.lightBlue),
                                border: Border.all(
                                  color: _hasError
                                      ? YanColors.destructiveRed
                                      : (filled
                                            ? YanColors.primaryBlue
                                            : YanColors.border),
                                  width: 1.5,
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _PinNumericKeypad(
                    onDigitTap: _onDigitTap,
                    onBackspaceTap: _onBackspace,
                    onResetTap: () => setState(() => _enteredPin = ''),
                  ),
                  const SizedBox(height: 16),
                  GestureDetector(
                    onTap: _switchToPasswordLogin,
                    child: const Padding(
                      padding: EdgeInsets.all(8.0),
                      child: Text(
                        'Parol orqali kirish yoki boshqa hisob tanlash',
                        style: TextStyle(
                          color: YanColors.primaryBlue,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onboarding & Authentication Entry Screen (IntroScreen)
// ═══════════════════════════════════════════════════════════════════════════

enum OnboardingMode {
  signIn,
  pinQuickUnlock,
  rolePicker,
  clientRegister,
  advocateRegister,
  assistantRegister,
}

class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen>
    with SingleTickerProviderStateMixin {
  OnboardingMode _mode = OnboardingMode.signIn;
  bool _isSigningIn = false;
  bool _obscureSignInPassword = true;
  static const int _maxQuickPinAttempts = 5;
  String _enteredQuickPin = '';
  int _failedQuickPinAttempts = 0;

  final ImagePicker _licensePicker = ImagePicker();
  File? _advocateLicenseFile;
  String? _advocateLicenseFileName;
  File? _guvohnomaFrontFile;
  String? _guvohnomaFrontFileName;
  File? _guvohnomaBackFile;
  String? _guvohnomaBackFileName;

  late final AnimationController _entranceController;

  final TextEditingController _signInPhoneController = TextEditingController();
  final TextEditingController _signInPasswordController =
      TextEditingController();

  final TextEditingController _regFirstNameController = TextEditingController();
  final TextEditingController _regSurnameController = TextEditingController();
  final TextEditingController _regPhoneController = TextEditingController();
  final TextEditingController _regStirController = TextEditingController();
  final TextEditingController _regLinkedAdvocateUuidController =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..forward();

    _putCursorAtEnd(_signInPhoneController);
    _putCursorAtEnd(_regPhoneController);
  }

  void _putCursorAtEnd(TextEditingController controller) {
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _signInPhoneController.dispose();
    _signInPasswordController.dispose();
    _regFirstNameController.dispose();
    _regSurnameController.dispose();
    _regPhoneController.dispose();
    _regStirController.dispose();
    _regLinkedAdvocateUuidController.dispose();
    super.dispose();
  }

  String _normalizeUzbekPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('998')) return '+$digits';
    return '+998$digits';
  }

  bool _hasUzbekPhone(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    return (digits.length == 9) ||
        (digits.length >= 12 && digits.startsWith('998'));
  }

  String get _selectedDbRole {
    switch (_mode) {
      case OnboardingMode.advocateRegister:
        return 'advocate';
      case OnboardingMode.assistantRegister:
        return 'assistant';
      case OnboardingMode.clientRegister:
      case OnboardingMode.rolePicker:
      case OnboardingMode.signIn:
      case OnboardingMode.pinQuickUnlock:
        return 'client';
    }
  }

  UserRole get _selectedUiRole {
    switch (_mode) {
      case OnboardingMode.advocateRegister:
        return UserRole.advokat;
      case OnboardingMode.assistantRegister:
        return UserRole.yordamchi;
      case OnboardingMode.clientRegister:
      case OnboardingMode.rolePicker:
      case OnboardingMode.signIn:
      case OnboardingMode.pinQuickUnlock:
        return UserRole.oddiy;
    }
  }

  Future<void> _pickAdvocateDocImage({
    required String docTarget,
    required ImageSource source,
  }) async {
    try {
      if (source == ImageSource.camera) {
        final camPerm = await Permission.camera.request();
        if (!camPerm.isGranted) {
          _showMessage(
            'Hujjatni suratga olish uchun ilovaga kamera ruxsatini bering.',
          );
          return;
        }
      }
      final picked = await _licensePicker.pickImage(
        source: source,
        imageQuality: 92,
      );
      if (picked != null) {
        setState(() {
          if (docTarget == 'license') {
            _advocateLicenseFile = File(picked.path);
            _advocateLicenseFileName = picked.name;
          } else if (docTarget == 'guvohnoma_front') {
            _guvohnomaFrontFile = File(picked.path);
            _guvohnomaFrontFileName = picked.name;
          } else if (docTarget == 'guvohnoma_back') {
            _guvohnomaBackFile = File(picked.path);
            _guvohnomaBackFileName = picked.name;
          }
        });
      }
    } catch (e) {
      _showMessage('Hujjat faylini tanlashda xatolik: $e');
    }
  }

  void _showAdvocateDocSourceSheet({
    required String docTarget,
    required String title,
  }) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(title),
        message: const Text(
          'Hujjat asl nusxasini tekshirish uchun aniq ko‘ringan rasm yoki skaner nusxasini tanlang:',
        ),
        actions: <Widget>[
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _pickAdvocateDocImage(
                docTarget: docTarget,
                source: ImageSource.gallery,
              );
            },
            child: const Text('Galereyadan tanlash (Rasm / Skaner)'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _pickAdvocateDocImage(
                docTarget: docTarget,
                source: ImageSource.camera,
              );
            },
            child: const Text('Kamerada suratga olish'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Bekor qilish'),
        ),
      ),
    );
  }

  void _proceedToSmsOtpScreen() {
    final first = _regFirstNameController.text.trim();
    final last = _regSurnameController.text.trim();
    final phone = _normalizeUzbekPhone(_regPhoneController.text);
    final stir = _regStirController.text.replaceAll(RegExp(r'\D'), '');

    if (first.isEmpty || last.isEmpty) {
      _showMessage('Iltimos, ism va familiyangizni to‘liq kiriting.');
      return;
    }
    if (!_hasUzbekPhone(phone)) {
      _showMessage(
        'Telefon raqamini +998 XX XXX XX XX shaklida to‘liq kiriting.',
      );
      return;
    }
    if (_mode == OnboardingMode.advocateRegister) {
      if (stir.length < 9) {
        _showMessage(
          'Iltimos, faoliyat ko‘rsatadigan tuzilma STIR (INN) raqamini 9 xonali shaklda to‘liq kiriting.',
        );
        return;
      }
      if (_advocateLicenseFile == null) {
        _showMessage(
          '1-hujjat: Iltimos, Advokatlik litsenziyangiz rasmini yuklang.',
        );
        return;
      }
      if (_guvohnomaFrontFile == null || _guvohnomaBackFile == null) {
        _showMessage(
          '2-hujjat: Iltimos, Advokatlik guvohnomangizning OLD va ORQA tarafi rasmlarini to‘liq yuklang.',
        );
        return;
      }
    }

    final fullName = '$first $last'.trim();
    final linkedAdvocateId = _regLinkedAdvocateUuidController.text.trim();

    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmsOtpVerificationScreen(
          phoneNumber: phone,
          fullName: fullName,
          dbRole: _selectedDbRole,
          uiRole: _selectedUiRole,
          associatedAdvocateId:
              linkedAdvocateId.isEmpty ? null : linkedAdvocateId,
          stirNumber: stir.isEmpty ? null : stir,
          advocateLicenseFile: _advocateLicenseFile,
          advocateLicenseFileName: _advocateLicenseFileName,
          guvohnomaFrontFile: _guvohnomaFrontFile,
          guvohnomaFrontFileName: _guvohnomaFrontFileName,
          guvohnomaBackFile: _guvohnomaBackFile,
          guvohnomaBackFileName: _guvohnomaBackFileName,
        ),
      ),
    );
  }

  Future<void> _signInWithPhoneAndPassword() async {
    final phone = _normalizeUzbekPhone(_signInPhoneController.text);
    final password = _signInPasswordController.text;

    if (!_hasUzbekPhone(phone)) {
      _showMessage('Telefon raqamingizni to‘liq kiriting.');
      return;
    }
    if (password.length < 6) {
      _showMessage(
        'Hisob paroli kamida 6 ta belgidan (harf, raqam yoki belgi) iborat bo‘lishi kerak.',
      );
      return;
    }

    setState(() => _isSigningIn = true);
    final dummyEmail = formatPhoneAsDummyEmail(phone);

    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: dummyEmail,
        password: password,
      );

      final user = response.user;
      var resolvedName =
          user?.userMetadata?['full_name']?.toString() ??
          userProfile.value.displayName;
      var resolvedRole = mapDbRoleToUserRole(
        user?.userMetadata?['role']?.toString(),
      );

      String savedRegion = '';
      String savedDistrict = '';
      String savedStreet = '';
      String savedPassport = '';
      String savedBirthDate = '';
      String savedSpec = '';
      String savedLicense = '';
      int savedExp = 0;
      String savedBio = '';
      String savedAvatarB64 = '';

      if (user != null) {
        try {
          final profileRow = await Supabase.instance.client
              .from('profiles')
              .select()
              .eq('id', user.id)
              .maybeSingle();
          if (profileRow != null) {
            resolvedName =
                profileRow['full_name']?.toString() ?? resolvedName;
            resolvedRole = mapDbRoleToUserRole(
              profileRow['role']?.toString(),
            );
            final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(
              profileRow['public_key']?.toString(),
            );
            final advMeta = env['advocate_profile'] is Map
                ? Map<String, dynamic>.from(env['advocate_profile'] as Map)
                : const <String, dynamic>{};
            String pickStr(String key) {
              final fromEnv = (advMeta[key]?.toString() ?? '').trim();
              if (fromEnv.isNotEmpty) return fromEnv;
              return (profileRow[key]?.toString() ?? '').trim();
            }
            // Read private PII from owner-only `user_private_profiles` table
            try {
              final privRow = await Supabase.instance.client
                  .from('user_private_profiles')
                  .select()
                  .eq('user_id', user.id)
                  .maybeSingle();
              if (privRow != null) {
                savedRegion = (privRow['region']?.toString() ?? '').trim();
                savedDistrict = (privRow['district']?.toString() ?? '').trim();
                savedStreet = (privRow['street_address']?.toString() ?? '').trim();
                savedPassport = (privRow['passport_or_pinfl']?.toString() ?? '').trim();
                savedBirthDate = (privRow['birth_date']?.toString() ?? '').trim();
              }
            } catch (_) {}
            if (savedRegion.isEmpty) savedRegion = pickStr('region');
            if (savedDistrict.isEmpty) savedDistrict = pickStr('district');
            if (savedStreet.isEmpty) savedStreet = pickStr('street_address');
            if (savedPassport.isEmpty) savedPassport = pickStr('passport_or_pinfl');
            if (savedBirthDate.isEmpty) savedBirthDate = pickStr('birth_date');
            if (savedBirthDate.isEmpty) {
              savedBirthDate = (env['birth_date']?.toString() ?? '').trim();
            }
            savedSpec = pickStr('specialization');
            savedLicense = pickStr('license_number');
            savedBio = pickStr('bio');
            savedAvatarB64 = pickStr('avatar_base64');
            final expRaw = advMeta['experience_years'] ?? profileRow['experience_years'];
            if (expRaw is num && expRaw.toInt() > 0) {
              savedExp = expRaw.toInt();
            } else {
              final parsedExp = int.tryParse((expRaw?.toString() ?? '').trim()) ?? 0;
              if (parsedExp > 0) savedExp = parsedExp;
            }
          }
        } catch (_) {}
      }

      userProfile.value = UserProfileData(
        clientId: user?.id ?? '',
        displayName: resolvedName,
        phone: phone,
        email: dummyEmail,
        region: savedRegion,
        district: savedDistrict,
        streetAddress: savedStreet,
        passportOrPinfl: savedPassport,
        birthDate: savedBirthDate,
        roleType: resolvedRole,
        role: resolvedRole.label,
        lawyerSpecialization: savedSpec,
        lawyerLicenseNumber: savedLicense,
        lawyerExperienceYears: savedExp,
        lawyerBio: savedBio,
        avatarBase64: savedAvatarB64,
      );

      if (!mounted) return;
      if (!userProfile.value.hasPinCode) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => LocalPhonePinSetupScreen(
              fullName: resolvedName,
              phoneNumber: phone,
            ),
          ),
        );
      } else {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const MainDashboard()),
        );
      }
    } on AuthException catch (e) {
      _showMessage(
        'Kirishda xatolik: ${e.message}\n\nTelefon raqami yoki parol noto‘g‘ri, yoxud avval "Ro‘yxatdan o‘tish" tugmasini bosing.',
      );
    } catch (e) {
      _showMessage('Ulanishda xatolik: $e');
    } finally {
      if (mounted) setState(() => _isSigningIn = false);
    }
  }

  void _onQuickPinDigit(String digit) {
    if (_enteredQuickPin.length >= 4) return;
    setState(() => _enteredQuickPin += digit);

    if (_enteredQuickPin.length == 4) {
      final savedPin = userProfile.value.pinCode?.trim();
      if (savedPin == null || savedPin.isEmpty) {
        setState(() {
          _enteredQuickPin = '';
          _mode = OnboardingMode.signIn;
        });
        _showMessage('Xavfsizlik uchun parol orqali tizimga kiring.');
        return;
      }

      if (savedPin == _enteredQuickPin) {
        _failedQuickPinAttempts = 0;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const MainDashboard()),
        );
      } else {
        _failedQuickPinAttempts++;
        if (_failedQuickPinAttempts >= _maxQuickPinAttempts) {
          userProfile.value = userProfile.value.copyWith(clearPinCode: true);
          setState(() {
            _enteredQuickPin = '';
            _failedQuickPinAttempts = 0;
            _mode = OnboardingMode.signIn;
          });
          _showMessage(
            'PIN-kod 5 marta noto‘g‘ri kiritildi. Xavfsizlik uchun asosiy parol orqali kiring.',
          );
          return;
        }
        final remaining = _maxQuickPinAttempts - _failedQuickPinAttempts;
        setState(() => _enteredQuickPin = '');
        _showMessage(
          'PIN-kod noto‘g‘ri. Qolgan urinishlar: $remaining ta.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9FC),
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(20, 24, 20, 20 + bottomInset),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 44).clamp(0.0, double.infinity),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    children: <Widget>[
                      const SizedBox(height: 4),
                      _buildBrand(),
                      const SizedBox(height: 22),
                      _buildOnboardingCard(),
                      const Spacer(),
                      const SizedBox(height: 24),
                      _buildFooter(),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBrand() {
    final fade = CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOut,
    );

    return FadeTransition(
      opacity: fade,
      child: Column(
        children: <Widget>[
          SizedBox(
            width: 112,
            height: 112,
            child: Image.asset(
              'assets/logo.png',
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
              isAntiAlias: true,
              errorBuilder: (_, __, ___) => const Icon(
                CupertinoIcons.shield_lefthalf_fill,
                size: 84,
                color: Color(0xFF1675D1),
              ),
            ),
          ),
          const SizedBox(height: 10),
          RichText(
            text: const TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: 'YAN',
                  style: TextStyle(
                    color: Color(0xFF12356B),
                    fontSize: 33,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    height: 1.05,
                  ),
                ),
                TextSpan(
                  text: '360',
                  style: TextStyle(
                    color: Color(0xFF1675D1),
                    fontSize: 33,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    height: 1.05,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Huquqiy xizmatlar — yagona raqamli platformada',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: Color(0xFF64748B),
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOnboardingCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE6EDF6), width: 1),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFF12356B).withValues(alpha: 0.055),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: switch (_mode) {
          OnboardingMode.signIn => _buildSignInView(),
          OnboardingMode.pinQuickUnlock => _buildPinQuickUnlockView(),
          OnboardingMode.rolePicker => _buildRolePickerView(),
          OnboardingMode.clientRegister => _buildRegistrationFormView(
            title: 'Mijoz sifatida ro‘yxatdan o‘tish',
            roleBadge: 'MIJOZ',
          ),
          OnboardingMode.advocateRegister => _buildRegistrationFormView(
            title: 'Advokat sifatida ro‘yxatdan o‘tish',
            roleBadge: 'ADVOKAT',
            showLicenseUpload: true,
          ),
          OnboardingMode.assistantRegister => _buildRegistrationFormView(
            title: 'Advokat yordamchisi',
            roleBadge: 'YORDAMCHI',
            showLinkedAdvocateField: true,
          ),
        },
      ),
    );
  }

  Widget _buildSignInView() {
    return Column(
      key: const ValueKey<String>('mode-signin'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Hisobga kirish',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: Color(0xFF12356B),
            letterSpacing: -0.3,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Telefon raqamingiz va parolingizni kiriting',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
            color: Color(0xFF64748B),
            height: 1.4,
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'TELEFON RAQAMI',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.7,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 8),
        _UzbekPhoneField(controller: _signInPhoneController),
        const SizedBox(height: 16),
        const Text(
          'HISOB PAROLI',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.7,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 8),
        _PasswordTextField(
          controller: _signInPasswordController,
          hintText: 'Parolingizni kiriting',
          obscureText: _obscureSignInPassword,
          onToggleObscure: () => setState(
            () => _obscureSignInPassword = !_obscureSignInPassword,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _showForgotPasswordSheet,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: const Color(0xFF1675D1),
            ),
            child: const Text(
              'Parolni unutdingizmi?',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1675D1),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _SolidPrimaryButton(
          label: 'Tizimga kirish',
          icon: Icons.arrow_forward_rounded,
          isLoading: _isSigningIn,
          onPressed: _isSigningIn ? null : _signInWithPhoneAndPassword,
        ),
        const SizedBox(height: 12),
        _SolidSecondaryButton(
          icon: Icons.person_add_alt_1_outlined,
          label: 'Ro‘yxatdan o‘tish',
          active: false,
          onPressed: () =>
              setState(() => _mode = OnboardingMode.rolePicker),
        ),
      ],
    );
  }

  Future<void> _showForgotPasswordSheet() async {
    final phoneCtrl = TextEditingController(
      text: _signInPhoneController.text.trim().isNotEmpty
          ? _signInPhoneController.text.trim()
          : '+998 ',
    );
    final codeCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();

    var step = 1; // 1 = enter phone & send OTP, 2 = enter OTP & new password
    var busy = false;
    var obscureNew = true;
    String? errorMsg;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> sendResetCode() async {
              final digits = phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
              final normalized = digits.length == 9 ? '998$digits' : digits;
              if (normalized.length != 12 || !normalized.startsWith('998')) {
                setSheetState(
                  () => errorMsg =
                      'Telefon raqamini +998 XX XXX XX XX shaklida kiriting.',
                );
                return;
              }
              setSheetState(() {
                busy = true;
                errorMsg = null;
              });
              try {
                await Supabase.instance.client.functions.invoke(
                  'sms-otp',
                  body: <String, dynamic>{
                    'action': 'send',
                    'phone': '+$normalized',
                    'purpose': 'password_reset',
                  },
                );
                setSheetState(() {
                  step = 2;
                  busy = false;
                });
              } on FunctionException catch (e) {
                final details = e.details;
                final serverErr = details is Map && details['error'] != null
                    ? details['error'].toString()
                    : 'SMS kodni yuborib bo‘lmadi.';
                setSheetState(() {
                  errorMsg = serverErr;
                  busy = false;
                });
              } catch (_) {
                setSheetState(() {
                  errorMsg = 'Internet aloqasini tekshirib qaytadan urinib ko‘ring.';
                  busy = false;
                });
              }
            }

            Future<void> submitNewPassword() async {
              final digits = phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
              final normalized = digits.length == 9 ? '998$digits' : digits;
              final code = codeCtrl.text.replaceAll(RegExp(r'\D'), '');
              final np = newPassCtrl.text;
              final cp = confirmPassCtrl.text;

              if (code.length != 6) {
                setSheetState(() => errorMsg = '6 xonali SMS kodni kiriting.');
                return;
              }
              if (np.length < 6) {
                setSheetState(
                  () => errorMsg = 'Yangi parol kamida 6 ta belgidan iborat bo‘lishi kerak.',
                );
                return;
              }
              if (np != cp) {
                setSheetState(() => errorMsg = 'Parollar bir-biriga mos kelmadi.');
                return;
              }

              setSheetState(() {
                busy = true;
                errorMsg = null;
              });
              try {
                await Supabase.instance.client.functions.invoke(
                  'sms-otp',
                  body: <String, dynamic>{
                    'action': 'reset_password',
                    'phone': '+$normalized',
                    'code': code,
                    'new_password': np,
                  },
                );
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
                if (mounted) {
                  _signInPhoneController.text = '+$normalized';
                  _signInPasswordController.clear();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Parol muvaffaqiyatli yangilandi! Endi yangi parol bilan kiring.',
                      ),
                      backgroundColor: Color(0xFF10B981),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              } on FunctionException catch (e) {
                final details = e.details;
                final serverErr = details is Map && details['error'] != null
                    ? details['error'].toString()
                    : 'Parolni yangilab bo‘lmadi.';
                setSheetState(() {
                  errorMsg = serverErr;
                  busy = false;
                });
              } catch (_) {
                setSheetState(() {
                  errorMsg = 'Tarmoq xatoligi. Qaytadan urinib ko‘ring.';
                  busy = false;
                });
              }
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                22,
                16,
                22,
                MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Parolni tiklash',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      step == 1
                          ? 'Ro‘yxatdan o‘tgan telefon raqamingizni kiriting. Sizga 6 xonali SMS tasdiqlash kodi yuboriladi.'
                          : 'Telefoningizga kelgan 6 xonali kodni va yangi parolingizni kiriting.',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF64748B),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (errorMsg != null) ...<Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFECDD3)),
                        ),
                        child: Text(
                          errorMsg!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFE11D48),
                          ),
                        ),
                      ),
                    ],
                    TextField(
                      controller: phoneCtrl,
                      enabled: step == 1 && !busy,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        labelText: 'Telefon raqam',
                        hintText: '+998 90 123 45 67',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    if (step == 2) ...<Widget>[
                      const SizedBox(height: 12),
                      TextField(
                        controller: codeCtrl,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: InputDecoration(
                          labelText: '6 xonali SMS kod',
                          counterText: '',
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: newPassCtrl,
                        enabled: !busy,
                        obscureText: obscureNew,
                        decoration: InputDecoration(
                          labelText: 'Yangi parol (kamida 6 belgi)',
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscureNew
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () =>
                                setSheetState(() => obscureNew = !obscureNew),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: confirmPassCtrl,
                        enabled: !busy,
                        obscureText: obscureNew,
                        decoration: InputDecoration(
                          labelText: 'Yangi parolni tasdiqlang',
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: busy
                            ? null
                            : (step == 1 ? sendResetCode : submitNewPassword),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1677FF),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          busy
                              ? 'Kuting...'
                              : (step == 1
                                  ? 'Tasdiqlash kodini yuborish'
                                  : 'Parolni yangilash'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Center(
                      child: Text(
                        'Raqamingizga kira olmasangiz: huquqda@gmail.com',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    Future<void>.delayed(const Duration(milliseconds: 400), () {
      phoneCtrl.dispose();
      codeCtrl.dispose();
      newPassCtrl.dispose();
      confirmPassCtrl.dispose();
    });
  }

  Widget _buildPinQuickUnlockView() {
    return Column(
      key: const ValueKey<String>('mode-pin-unlock'),
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onTap: () => setState(() => _mode = OnboardingMode.signIn),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  CupertinoIcons.chevron_left,
                  size: 15,
                  color: YanColors.primaryBlue,
                ),
                SizedBox(width: 4),
                Text(
                  'Parol orqali kirishga qaytish',
                  style: TextStyle(
                    color: YanColors.primaryBlue,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '4 xonali PIN-kodni kiriting',
          style: TextStyle(
            color: YanColors.primaryNavy,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${userProfile.value.displayName} hisobiga tezkor kirish',
          style: const TextStyle(
            color: YanColors.mutedText,
            fontSize: 12.4,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List<Widget>.generate(4, (index) {
            final filled = index < _enteredQuickPin.length;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              margin: const EdgeInsets.symmetric(horizontal: 10),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled ? YanColors.primaryBlue : YanColors.lightBlue,
                border: Border.all(
                  color: filled ? YanColors.primaryBlue : YanColors.border,
                  width: 1.4,
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 18),
        _PinNumericKeypad(
          onDigitTap: _onQuickPinDigit,
          onBackspaceTap: () {
            if (_enteredQuickPin.isNotEmpty) {
              setState(
                () => _enteredQuickPin = _enteredQuickPin.substring(
                  0,
                  _enteredQuickPin.length - 1,
                ),
              );
            }
          },
          onResetTap: () => setState(() => _enteredQuickPin = ''),
        ),
      ],
    );
  }

  Widget _buildRolePickerView() {
    return Column(
      key: const ValueKey<String>('mode-role-picker'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        GestureDetector(
          onTap: () => setState(() => _mode = OnboardingMode.signIn),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                CupertinoIcons.chevron_left,
                size: 15,
                color: YanColors.primaryBlue,
              ),
              SizedBox(width: 4),
              Text(
                'Kirish oynasiga qaytish',
                style: TextStyle(
                  color: YanColors.primaryBlue,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Kim sifatida ro‘yxatdan o‘tasiz?',
          style: TextStyle(
            color: Color(0xFF12356B),
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 16),
        _RoleOnboardingChoiceCard(
          icon: CupertinoIcons.person_crop_circle_fill,
          title: 'Mijoz (Foydalanuvchi)',
          badge: 'MIJOZ',
          isHighlighted: true,
          onTap: () => setState(() => _mode = OnboardingMode.clientRegister),
        ),
        const SizedBox(height: 10),
        _RoleOnboardingChoiceCard(
          icon: CupertinoIcons.briefcase_fill,
          title: 'Litsenziyali Advokat',
          badge: 'ADVOKAT',
          isHighlighted: false,
          onTap: () => setState(() => _mode = OnboardingMode.advocateRegister),
        ),
        const SizedBox(height: 10),
        _RoleOnboardingChoiceCard(
          icon: CupertinoIcons.person_2_fill,
          title: 'Advokat Yordamchisi',
          badge: 'YORDAMCHI',
          isHighlighted: false,
          onTap: () => setState(() => _mode = OnboardingMode.assistantRegister),
        ),
      ],
    );
  }

  Widget _buildRegistrationFormView({
    required String title,
    String subtitle = '',
    required String roleBadge,
    bool showLicenseUpload = false,
    bool showLinkedAdvocateField = false,
  }) {
    return Column(
      key: ValueKey<String>('reg-$roleBadge'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        GestureDetector(
          onTap: () => setState(() => _mode = OnboardingMode.rolePicker),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                CupertinoIcons.chevron_left,
                size: 15,
                color: YanColors.primaryBlue,
              ),
              SizedBox(width: 4),
              Text(
                'Rol tanlashga qaytish',
                style: TextStyle(
                  color: YanColors.primaryBlue,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: YanColors.lightBlue,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                roleBadge,
                style: const TextStyle(
                  color: YanColors.primaryBlue,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
        if (subtitle.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
        const SizedBox(height: 16),
        _CleanTextField(
          controller: _regFirstNameController,
          hintText: 'Ismingiz',
          keyboardType: TextInputType.name,
          icon: Icons.person_outline_rounded,
        ),
        const SizedBox(height: 12),
        _CleanTextField(
          controller: _regSurnameController,
          hintText: 'Familiyangiz',
          keyboardType: TextInputType.name,
          icon: Icons.person_outline_rounded,
        ),
        const SizedBox(height: 10),
        _UzbekPhoneField(controller: _regPhoneController),
        if (showLicenseUpload) ...<Widget>[
          const SizedBox(height: 10),
          _CleanTextField(
            controller: _regStirController,
            hintText: 'Faoliyat ko‘rsatadigan tuzilma STIR (9 xonali)',
            keyboardType: TextInputType.number,
            icon: CupertinoIcons.number_square_fill,
            maxLength: 9,
          ),
          const SizedBox(height: 12),
          const Text(
            'TASDIQLOVCHI HUJJATLARNI YUKLANG (3 TA):',
            style: TextStyle(
              color: YanColors.mutedText,
              fontSize: 10.4,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 8),
          _AdvocateLicenseUploadCard(
            title: '1. Advokatlik litsenziyasi',
            subtitle: 'Litsenziya asl nusxasi rasmi yoki skaneri',
            licenseFile: _advocateLicenseFile,
            fileName: _advocateLicenseFileName,
            onUploadTap: () => _showAdvocateDocSourceSheet(
              docTarget: 'license',
              title: '1. Advokatlik litsenziyasini yuklash',
            ),
          ),
          const SizedBox(height: 9),
          _AdvocateLicenseUploadCard(
            title: '2. Advokatlik guvohnomasi (Old tarafi)',
            subtitle: 'Guvohnomaning old qismi (rasmli va muhrli tarafi)',
            licenseFile: _guvohnomaFrontFile,
            fileName: _guvohnomaFrontFileName,
            onUploadTap: () => _showAdvocateDocSourceSheet(
              docTarget: 'guvohnoma_front',
              title: 'Guvohnoma (Old tarafi) rasmini yuklash',
            ),
          ),
          const SizedBox(height: 9),
          _AdvocateLicenseUploadCard(
            title: '3. Advokatlik guvohnomasi (Orqa tarafi)',
            subtitle: 'Guvohnomaning orqa tarafini ham rasmga olib yuklang',
            licenseFile: _guvohnomaBackFile,
            fileName: _guvohnomaBackFileName,
            onUploadTap: () => _showAdvocateDocSourceSheet(
              docTarget: 'guvohnoma_back',
              title: 'Guvohnoma (Orqa tarafi) rasmini yuklash',
            ),
          ),
        ],
        if (showLinkedAdvocateField) ...<Widget>[
          const SizedBox(height: 10),
          _CleanTextField(
            controller: _regLinkedAdvocateUuidController,
            hintText: 'Advokat ID raqami',
            keyboardType: TextInputType.text,
            icon: CupertinoIcons.link,
          ),
        ],
        const SizedBox(height: 16),
        _SolidPrimaryButton(
          label: 'Davom etish',
          icon: CupertinoIcons.paperplane_fill,
          onPressed: _proceedToSmsOtpScreen,
        ),
      ],
    );
  }

  Widget _buildFooter() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 24,
              height: 1,
              color: const Color(0xFFD6E0EE),
            ),
            const SizedBox(width: 10),
            const Text(
              'YAN LEGAL FIRM MChJ',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: Color(0xFF64748B),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 24,
              height: 1,
              color: const Color(0xFFD6E0EE),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            GestureDetector(
              onTap: () => showYanLegalDocumentSheet(
                context,
                isPrivacyPolicy: true,
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  'Maxfiylik siyosati',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF1675D1),
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '|',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFFCBD5E1),
                ),
              ),
            ),
            GestureDetector(
              onTap: () => showYanLegalDocumentSheet(
                context,
                isPrivacyPolicy: false,
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  'Foydalanish shartlari',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF1675D1),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    showCupertinoDialog<void>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: const Text('YAN360'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(message),
          ),
          actions: <Widget>[
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Tushunarli'),
            ),
          ],
        );
      },
    );
  }
}

class _AdvocateLicenseUploadCard extends StatelessWidget {
  const _AdvocateLicenseUploadCard({
    required this.title,
    required this.subtitle,
    required this.licenseFile,
    required this.fileName,
    required this.onUploadTap,
  });

  final String title;
  final String subtitle;
  final File? licenseFile;
  final String? fileName;
  final VoidCallback onUploadTap;

  @override
  Widget build(BuildContext context) {
    final hasFile = licenseFile != null;

    return GestureDetector(
      onTap: onUploadTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: hasFile
              ? YanColors.successGreen.withValues(alpha: 0.10)
              : YanColors.lightBlue.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: hasFile ? YanColors.successGreen : YanColors.border,
            width: hasFile ? 1.4 : 1.1,
          ),
        ),
        child: Row(
          children: <Widget>[
            if (hasFile)
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.file(
                  licenseFile!,
                  width: 50,
                  height: 50,
                  fit: BoxFit.cover,
                ),
              )
            else
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: YanColors.primaryBlue,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  CupertinoIcons.cloud_upload_fill,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    hasFile ? '$title ✓' : title,
                    style: const TextStyle(
                      color: YanColors.primaryNavy,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2.5),
                  Text(
                    hasFile ? (fileName ?? 'yuklangan_hujjat.jpg') : subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: YanColors.mutedText,
                      fontSize: 11.2,
                      height: 1.24,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: hasFile ? YanColors.white : YanColors.primaryBlue,
                borderRadius: BorderRadius.circular(11),
                border: hasFile ? Border.all(color: YanColors.border) : null,
              ),
              child: Text(
                hasFile ? 'Almashtirish' : 'Yuklash',
                style: TextStyle(
                  color: hasFile ? YanColors.primaryNavy : Colors.white,
                  fontSize: 11.0,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleOnboardingChoiceCard extends StatelessWidget {
  const _RoleOnboardingChoiceCard({
    required this.icon,
    required this.title,
    required this.badge,
    this.subtitle = '',
    required this.isHighlighted,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String badge;
  final String subtitle;
  final bool isHighlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isHighlighted ? const Color(0xFFF2F8FF) : YanColors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isHighlighted ? YanColors.primaryBlue : YanColors.border,
            width: isHighlighted ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isHighlighted
                    ? YanColors.primaryBlue
                    : YanColors.lightBlue,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                color: isHighlighted ? Colors.white : YanColors.primaryNavy,
                size: 21,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          title,
                          style: const TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: YanColors.lightBlue,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            color: YanColors.primaryBlue,
                            fontSize: 9.2,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (subtitle.trim().isNotEmpty) ...<Widget>[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 11.6,
                        height: 1.28,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(
              CupertinoIcons.chevron_right,
              color: YanColors.primaryBlue,
              size: 17,
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STEP 1 OF 3: Real SMS OTP Verification Screen (Eskiz.uz)
// ═══════════════════════════════════════════════════════════════════════════

class SmsOtpVerificationScreen extends StatefulWidget {
  const SmsOtpVerificationScreen({
    super.key,
    required this.phoneNumber,
    required this.fullName,
    required this.dbRole,
    required this.uiRole,
    this.associatedAdvocateId,
    this.stirNumber,
    this.advocateLicenseFile,
    this.advocateLicenseFileName,
    this.guvohnomaFrontFile,
    this.guvohnomaFrontFileName,
    this.guvohnomaBackFile,
    this.guvohnomaBackFileName,
  });

  final String phoneNumber;
  final String fullName;
  final String dbRole;
  final UserRole uiRole;
  final String? associatedAdvocateId;
  final String? stirNumber;
  final File? advocateLicenseFile;
  final String? advocateLicenseFileName;
  final File? guvohnomaFrontFile;
  final String? guvohnomaFrontFileName;
  final File? guvohnomaBackFile;
  final String? guvohnomaBackFileName;

  @override
  State<SmsOtpVerificationScreen> createState() =>
      _SmsOtpVerificationScreenState();
}

class _SmsOtpVerificationScreenState extends State<SmsOtpVerificationScreen> {
  final TextEditingController _otpController = TextEditingController();
  final FocusNode _otpFocusNode = FocusNode();

  Timer? _resendTimer;
  int _resendSeconds = 0;
  bool _isSending = false;
  bool _isVerifying = false;
  bool _smsSentOnce = false;
  String? _errorText;
  String? _statusText;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _sendSmsOtp();
      }
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _otpController.dispose();
    _otpFocusNode.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _resendTimer?.cancel();
    if (seconds <= 0) {
      if (mounted) setState(() => _resendSeconds = 0);
      return;
    }
    if (mounted) setState(() => _resendSeconds = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds -= 1);
      }
    });
  }

  Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  Future<void> _sendSmsOtp() async {
    if (_isSending || _resendSeconds > 0) return;

    setState(() {
      _isSending = true;
      _errorText = null;
      _statusText = 'SMS tasdiqlash kodi yuborilmoqda...';
    });

    try {
      final res = await Supabase.instance.client.functions.invoke(
        'sms-otp',
        body: <String, dynamic>{
          'action': 'send',
          'phone': widget.phoneNumber,
          'purpose': 'register',
        },
      );

      final data = _decodeJsonMap(res.data);
      if (res.status == 200 && data?['sent'] == true) {
        final cooldown = (data?['cooldown_seconds'] as num?)?.toInt() ?? 60;
        if (!mounted) return;
        setState(() {
          _isSending = false;
          _smsSentOnce = true;
          _statusText =
              '${widget.phoneNumber} raqamiga 6 xonali SMS kod yuborildi.';
        });
        _startCooldown(cooldown);
        _otpFocusNode.requestFocus();
        return;
      }

      if (!mounted) return;
      setState(() {
        _isSending = false;
        _statusText = null;
        _errorText = data?['error']?.toString() ??
            'SMS yuborishda vaqtinchalik xatolik yuz berdi. Qaytadan urinib ko‘ring.';
      });
    } on FunctionException catch (e) {
      debugPrint('sms-otp send FunctionException (${e.status}): ${e.details}');
      final data = _decodeJsonMap(e.details);
      final retrySec = (data?['retry_after_seconds'] as num?)?.toInt();
      if (retrySec != null && retrySec > 0) {
        _startCooldown(retrySec);
      }
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _statusText = null;
        _errorText = data?['error']?.toString() ??
            'SMS yuborishda xatolik yuz berdi. Birozdan so‘ng qaytadan urinib ko‘ring.';
      });
    } catch (e) {
      debugPrint('sms-otp send network error: $e');
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _statusText = null;
        _errorText =
            'Internet aloqasi uzilgan. Aloqani tekshirib, qaytadan urinib ko‘ring.';
      });
    }
  }

  Future<void> _verifySmsOtp() async {
    if (_isVerifying) return;

    final code = _otpController.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      setState(() {
        _errorText = 'SMS orqali kelgan 6 xonali kodni to‘liq kiriting.';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isVerifying = true;
      _errorText = null;
    });

    try {
      final res = await Supabase.instance.client.functions.invoke(
        'sms-otp',
        body: <String, dynamic>{
          'action': 'verify',
          'phone': widget.phoneNumber,
          'code': code,
        },
      );

      final data = _decodeJsonMap(res.data);
      if (res.status == 200 && data?['verified'] == true) {
        if (!mounted) return;
        setState(() => _isVerifying = false);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AccountPasswordSetupScreen(
              phoneNumber: widget.phoneNumber,
              fullName: widget.fullName,
              dbRole: widget.dbRole,
              uiRole: widget.uiRole,
              associatedAdvocateId: widget.associatedAdvocateId,
              stirNumber: widget.stirNumber,
              advocateLicenseFile: widget.advocateLicenseFile,
              advocateLicenseFileName: widget.advocateLicenseFileName,
              guvohnomaFrontFile: widget.guvohnomaFrontFile,
              guvohnomaFrontFileName: widget.guvohnomaFrontFileName,
              guvohnomaBackFile: widget.guvohnomaBackFile,
              guvohnomaBackFileName: widget.guvohnomaBackFileName,
            ),
          ),
        );
        return;
      }

      if (!mounted) return;
      setState(() {
        _isVerifying = false;
        _errorText = data?['error']?.toString() ??
            'Tasdiqlash kodi noto‘g‘ri. Qaytadan urinib ko‘ring.';
      });
    } on FunctionException catch (e) {
      debugPrint('sms-otp verify FunctionException (${e.status}): ${e.details}');
      final data = _decodeJsonMap(e.details);
      if (!mounted) return;
      setState(() {
        _isVerifying = false;
        _errorText = data?['error']?.toString() ??
            'Tasdiqlash kodi noto‘g‘ri yoki muddati tugagan.';
      });
    } catch (e) {
      debugPrint('sms-otp verify network error: $e');
      if (!mounted) return;
      setState(() {
        _isVerifying = false;
        _errorText =
            'Internet aloqasi uzilgan. Aloqani tekshirib, qaytadan urinib ko‘ring.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _otpController.text.replaceAll(RegExp(r'\D'), '');

    return Scaffold(
      backgroundColor: YanColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DashboardBackground(),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: YanColors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: YanColors.border),
                          ),
                          child: const Icon(
                            CupertinoIcons.arrow_left,
                            color: YanColors.primaryNavy,
                            size: 19,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        '1/3-Qadam • SMS Tasdiqlash',
                        style: TextStyle(
                          color: YanColors.primaryNavy,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  LiquidGlassWindow(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: YanColors.primaryBlue,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            CupertinoIcons.chat_bubble_text_fill,
                            color: Colors.white,
                            size: 25,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'SMS tasdiqlash kodini kiriting',
                          style: TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _statusText ??
                              '${widget.phoneNumber} raqamiga 6 xonali SMS tasdiqlash kodi yuboriladi.',
                          style: const TextStyle(
                            color: YanColors.mutedText,
                            fontSize: 13.2,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 18),

                        GestureDetector(
                          onTap: () => _otpFocusNode.requestFocus(),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: List<Widget>.generate(6, (index) {
                              final char =
                                  index < code.length ? code[index] : '';
                              final active = index == code.length;
                              return Container(
                                width: 46,
                                height: 56,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: char.isNotEmpty
                                      ? YanColors.lightBlue
                                      : YanColors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _errorText != null
                                        ? const Color(0xFFDC2626)
                                        : (active || char.isNotEmpty
                                            ? YanColors.primaryBlue
                                            : YanColors.border),
                                    width: active ? 1.8 : 1.15,
                                  ),
                                ),
                                child: Text(
                                  char,
                                  style: const TextStyle(
                                    color: YanColors.primaryNavy,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),

                        Opacity(
                          opacity: 0.0,
                          child: SizedBox(
                            height: 1,
                            child: CupertinoTextField(
                              controller: _otpController,
                              focusNode: _otpFocusNode,
                              keyboardType: TextInputType.number,
                              inputFormatters: <TextInputFormatter>[
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              maxLength: 6,
                              onChanged: (val) {
                                setState(() => _errorText = null);
                                if (val.trim().length == 6 && !_isVerifying) {
                                  _verifySmsOtp();
                                }
                              },
                            ),
                          ),
                        ),

                        if (_errorText != null) ...<Widget>[
                          const SizedBox(height: 14),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFDC2626)
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              _errorText!,
                              style: const TextStyle(
                                color: Color(0xFFB91C1C),
                                fontSize: 12.6,
                                fontWeight: FontWeight.w600,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              _isSending
                                  ? 'Yuborilmoqda...'
                                  : (_resendSeconds > 0
                                      ? 'Qayta yuborish: ${_resendSeconds}s'
                                      : (_smsSentOnce
                                          ? 'SMS kelmadimi?'
                                          : 'Kod yuborilmadi')),
                              style: const TextStyle(
                                color: YanColors.mutedText,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextButton(
                              onPressed: (_isSending || _resendSeconds > 0)
                                  ? null
                                  : _sendSmsOtp,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Kodni qayta yuborish',
                                style: TextStyle(
                                  fontSize: 12.8,
                                  fontWeight: FontWeight.w700,
                                  color: (_isSending || _resendSeconds > 0)
                                      ? YanColors.subtleText
                                      : YanColors.primaryBlue,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        _SolidPrimaryButton(
                          label: _isVerifying
                              ? 'Tekshirilmoqda...'
                              : 'Tasdiqlash va Parol yaratish',
                          icon: CupertinoIcons.arrow_right,
                          isLoading: _isVerifying,
                          onPressed: _isVerifying ? null : _verifySmsOtp,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STEP 2 OF 3: 6+ Character Account Password Setup & Real Supabase SignUp
// ═══════════════════════════════════════════════════════════════════════════

class AccountPasswordSetupScreen extends StatefulWidget {
  const AccountPasswordSetupScreen({
    super.key,
    required this.phoneNumber,
    required this.fullName,
    required this.dbRole,
    required this.uiRole,
    this.associatedAdvocateId,
    this.stirNumber,
    this.advocateLicenseFile,
    this.advocateLicenseFileName,
    this.guvohnomaFrontFile,
    this.guvohnomaFrontFileName,
    this.guvohnomaBackFile,
    this.guvohnomaBackFileName,
  });

  final String phoneNumber;
  final String fullName;
  final String dbRole;
  final UserRole uiRole;
  final String? associatedAdvocateId;
  final String? stirNumber;
  final File? advocateLicenseFile;
  final String? advocateLicenseFileName;
  final File? guvohnomaFrontFile;
  final String? guvohnomaFrontFileName;
  final File? guvohnomaBackFile;
  final String? guvohnomaBackFileName;

  @override
  State<AccountPasswordSetupScreen> createState() =>
      _AccountPasswordSetupScreenState();
}

class _AccountPasswordSetupScreenState
    extends State<AccountPasswordSetupScreen> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _obscurePass = true;
  bool _obscureConfirm = true;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _passwordController.addListener(_onChanged);
    _confirmPasswordController.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _passwordController
      ..removeListener(_onChanged)
      ..dispose();
    _confirmPasswordController
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  bool get _hasMin6Chars => _passwordController.text.length >= 6;
  bool get _passwordsMatch =>
      _passwordController.text.isNotEmpty &&
      _passwordController.text == _confirmPasswordController.text;

  /// Uploads advocate verification documents strictly to the PRIVATE
  /// `advocate_licenses` bucket under `<advocateUuid>/<docLabel>.<ext>`.
  /// Never falls back to `chat_media` and never generates public URLs.
  Future<String> _uploadSingleVerificationDoc({
    required File file,
    required String? originalName,
    required String safeAdvocateName,
    required String advocateUuid,
    required String docLabel,
  }) async {
    final ext = (originalName ?? file.path).split('.').last.toLowerCase();
    final validExt = <String>['jpg', 'jpeg', 'png', 'webp', 'pdf'].contains(ext)
        ? ext
        : 'jpg';
    final cleanName = safeAdvocateName.isEmpty ? 'advokat' : safeAdvocateName;
    final objectPath = '$advocateUuid/${cleanName}_$docLabel.$validExt';

    await Supabase.instance.client.storage
        .from('advocate_licenses')
        .upload(
          objectPath,
          file,
          fileOptions: const FileOptions(upsert: true),
        );
    return objectPath;
  }

  Future<String?> _uploadAdvocateLicenseToSupabase({
    required String advocateUuid,
    required String fullName,
    required String phone,
    required File licenseFile,
  }) async {
    final safeName = fullName
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');

    final licenseUrl = await _uploadSingleVerificationDoc(
      file: licenseFile,
      originalName: widget.advocateLicenseFileName,
      safeAdvocateName: safeName,
      advocateUuid: advocateUuid,
      docLabel: '1_litsenziya',
    );

    String? guvohnomaFrontUrl;
    if (widget.guvohnomaFrontFile != null) {
      guvohnomaFrontUrl = await _uploadSingleVerificationDoc(
        file: widget.guvohnomaFrontFile!,
        originalName: widget.guvohnomaFrontFileName,
        safeAdvocateName: safeName,
        advocateUuid: advocateUuid,
        docLabel: '2_guvohnoma_oldi',
      );
    }

    String? guvohnomaBackUrl;
    if (widget.guvohnomaBackFile != null) {
      guvohnomaBackUrl = await _uploadSingleVerificationDoc(
        file: widget.guvohnomaBackFile!,
        originalName: widget.guvohnomaBackFileName,
        safeAdvocateName: safeName,
        advocateUuid: advocateUuid,
        docLabel: '3_guvohnoma_orqa',
      );
    }

    try {
      await Supabase.instance.client.from('advocate_licenses').upsert(
        <String, dynamic>{
          'advocate_id': advocateUuid,
          'full_name': fullName,
          'phone': phone,
          'stir_number': widget.stirNumber ?? '',
          'bucket_id': 'advocate_licenses',
          'license_file_path': licenseUrl,
          'license_file_url': '',
          'guvohnoma_front_url': guvohnomaFrontUrl ?? '',
          'guvohnoma_back_url': guvohnomaBackUrl ?? '',
          'verification_status': 'pending',
        },
      );
    } catch (_) {
      try {
        await Supabase.instance.client.from('advocate_licenses').upsert(
          <String, dynamic>{
            'advocate_id': advocateUuid,
            'full_name': '$fullName (STIR: ${widget.stirNumber ?? "-"})',
            'phone': phone,
            'license_file_path': licenseUrl,
            'license_file_url': '',
            'verification_status': 'pending',
          },
        );
      } catch (_) {}
    }

    return licenseUrl;
  }

  Future<void> _registerRealAccountInSupabase() async {
    final password = _passwordController.text;
    final confirm = _confirmPasswordController.text;

    if (password.length < 6) {
      _showErrorDialog(
        'Parol kamida 6 ta belgidan (harf, raqam yoki maxsus belgi) iborat bo‘lishi shart.',
      );
      return;
    }
    if (password != confirm) {
      _showErrorDialog(
        'Kiritilgan parollar bir-biriga mos kelmadi. Iltimos, tekshirib qaytadan kiriting.',
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);

    final dummyEmail = formatPhoneAsDummyEmail(widget.phoneNumber);

    final random = Random.secure();
    final keyBytes = List<int>.generate(32, (_) => random.nextInt(256));
    final publicKeyBase64 = 'PUB-X25519-${base64UrlEncode(keyBytes)}';

    final metadata = <String, dynamic>{
      'role': widget.dbRole,
      'full_name': widget.fullName,
      if (widget.associatedAdvocateId != null &&
          widget.associatedAdvocateId!.trim().isNotEmpty)
        'associated_advocate_id': widget.associatedAdvocateId!.trim(),
    };

    try {
      final AuthResponse response = await Supabase.instance.client.auth.signUp(
        email: dummyEmail,
        password: password,
        data: metadata,
      );
      if (response.user != null &&
          (response.user!.identities?.isEmpty ?? false)) {
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        _showErrorDialog(
          'Ushbu telefon raqami allaqachon ro‘yxatdan o‘tgan.\nIltimos, «Kirish» bo‘limi orqali tizimga kiring yoki parolni tiklang.',
        );
        return;
      }

      final createdUser = response.user;
      String? uploadedLicenseRef;

      if (createdUser != null) {
        if (widget.dbRole == 'advocate' && widget.advocateLicenseFile != null) {
          uploadedLicenseRef = await _uploadAdvocateLicenseToSupabase(
            advocateUuid: createdUser.id,
            fullName: widget.fullName,
            phone: widget.phoneNumber,
            licenseFile: widget.advocateLicenseFile!,
          );
        }

        try {
          await Supabase.instance.client
              .from('profiles')
              .update(<String, dynamic>{
                'public_key': publicKeyBase64,
                'full_name': widget.fullName,
              })
              .eq('id', createdUser.id);
        } catch (_) {}
      }

      final shortUuid = createdUser != null
          ? createdUser.id.substring(0, 8).toUpperCase()
          : '8492';

      userProfile.value = UserProfileData(
        clientId: 'YAN-$shortUuid',
        displayName: widget.fullName,
        phone: widget.phoneNumber,
        email: dummyEmail,
        roleType: widget.uiRole,
        role: widget.uiRole.label,
        lawyerLicenseNumber: (widget.stirNumber?.trim().isNotEmpty ?? false)
            ? 'STIR: ${widget.stirNumber!.trim()}'
            : '',
      );

      await ActivityHistoryRepository.instance.record(
        title: 'Hisob yaratildi (${widget.uiRole.label})',
        description: uploadedLicenseRef != null
            ? 'Advokat: ${widget.fullName} • Hujjatlar tasdiqlash uchun yuklandi'
            : 'F.I.Sh.: ${widget.fullName} • Tel: ${widget.phoneNumber}',
        category: ActivityCategory.profile,
        statusLabel: 'Faol',
      );

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => LocalPhonePinSetupScreen(
            fullName: widget.fullName,
            phoneNumber: widget.phoneNumber,
          ),
        ),
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      final lower = e.message.toLowerCase();
      if (lower.contains('already registered') ||
          lower.contains('already exists') ||
          lower.contains('user_already_exists')) {
        _showErrorDialog(
          'Ushbu telefon raqami allaqachon ro‘yxatdan o‘tgan.\nIltimos, «Kirish» bo‘limi orqali tizimga kiring yoki parolni tiklang.',
        );
      } else {
        _showErrorDialog('Ro‘yxatdan o‘tishda xatolik:\n${e.message}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showErrorDialog('Tarmoq xatoligi:\n$e');
    }
  }

  void _showErrorDialog(String msg) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('YAN360'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(msg),
        ),
        actions: <Widget>[
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tushunarli'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: YanColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DashboardBackground(),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: YanColors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: YanColors.border),
                          ),
                          child: const Icon(
                            CupertinoIcons.arrow_left,
                            color: YanColors.primaryNavy,
                            size: 19,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Parol yaratish',
                          style: TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),

                  LiquidGlassWindow(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: YanColors.primaryBlue,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            CupertinoIcons.lock_shield_fill,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: 15),
                        const Text(
                          'Hisobingiz uchun parol o‘rnating',
                          style: TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 18),

                        _PasswordTextField(
                          controller: _passwordController,
                          hintText: 'Yangi parol (kamida 6 ta belgi)',
                          obscureText: _obscurePass,
                          onToggleObscure: () =>
                              setState(() => _obscurePass = !_obscurePass),
                        ),
                        const SizedBox(height: 11),
                        _PasswordTextField(
                          controller: _confirmPasswordController,
                          hintText: 'Parolni tasdiqlang',
                          obscureText: _obscureConfirm,
                          onToggleObscure: () => setState(
                            () => _obscureConfirm = !_obscureConfirm,
                          ),
                        ),
                        const SizedBox(height: 13),

                        _PasswordRuleRow(
                          passed: _hasMin6Chars,
                          text:
                              'Kamida 6 ta belgi (harf, raqam yoki belgi: a-z, 0-9, @#\$)',
                        ),
                        const SizedBox(height: 6),
                        _PasswordRuleRow(
                          passed: _passwordsMatch,
                          text: 'Ikkala parol bir-biriga mos',
                        ),
                        const SizedBox(height: 20),

                        _SolidPrimaryButton(
                          label: 'Parolni saqlash',
                          icon: Icons.arrow_forward_rounded,
                          isLoading: _isSubmitting,
                          onPressed: _isSubmitting
                              ? null
                              : _registerRealAccountInSupabase,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PasswordRuleRow extends StatelessWidget {
  const _PasswordRuleRow({required this.passed, required this.text});

  final bool passed;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(
          passed
              ? CupertinoIcons.checkmark_circle_fill
              : CupertinoIcons.circle,
          size: 16,
          color: passed ? YanColors.successGreen : YanColors.subtleText,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: passed ? YanColors.primaryNavy : YanColors.mutedText,
              fontSize: 11.8,
              fontWeight: passed ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _PasswordTextField extends StatelessWidget {
  const _PasswordTextField({
    required this.controller,
    required this.hintText,
    required this.obscureText,
    required this.onToggleObscure,
  });

  final TextEditingController controller;
  final String hintText;
  final bool obscureText;
  final VoidCallback onToggleObscure;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: TextInputType.visiblePassword,
        cursorColor: const Color(0xFF1675D1),
        style: const TextStyle(
          color: Color(0xFF172B4D),
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: const Color(0xFFF8FAFD),
          hintText: hintText,
          hintStyle: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 14.2,
            fontWeight: FontWeight.w400,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          prefixIcon: const Icon(
            Icons.lock_outline_rounded,
            size: 19,
            color: Color(0xFF1675D1),
          ),
          suffixIcon: IconButton(
            onPressed: onToggleObscure,
            splashRadius: 20,
            icon: Icon(
              obscureText
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 20,
              color: const Color(0xFF64748B),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFDCE5F2), width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF1675D1), width: 1.5),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// STEP 3 OF 3: Local 4-Digit Phone PIN Setup Screen
// ═══════════════════════════════════════════════════════════════════════════

class LocalPhonePinSetupScreen extends StatefulWidget {
  const LocalPhonePinSetupScreen({
    super.key,
    required this.fullName,
    required this.phoneNumber,
  });

  final String fullName;
  final String phoneNumber;

  @override
  State<LocalPhonePinSetupScreen> createState() =>
      _LocalPhonePinSetupScreenState();
}

class _LocalPhonePinSetupScreenState extends State<LocalPhonePinSetupScreen> {
  String _firstPin = '';
  String _confirmPin = '';
  bool _isConfirmStep = false;

  String get _currentPin => _isConfirmStep ? _confirmPin : _firstPin;

  void _onKeyTap(String digit) {
    if (_currentPin.length >= 4) return;

    setState(() {
      if (_isConfirmStep) {
        _confirmPin += digit;
      } else {
        _firstPin += digit;
      }
    });

    if (!_isConfirmStep && _firstPin.length == 4) {
      Future<void>.delayed(const Duration(milliseconds: 180), () {
        if (mounted) setState(() => _isConfirmStep = true);
      });
    } else if (_isConfirmStep && _confirmPin.length == 4) {
      if (_confirmPin != _firstPin) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: YanColors.destructiveRed,
            content: Text(
              'PIN-kodlar mos kelmadi. Iltimos, qaytadan kiriting.',
            ),
          ),
        );
        setState(() {
          _firstPin = '';
          _confirmPin = '';
          _isConfirmStep = false;
        });
      } else {
        _saveLocalPhonePinAndOpenApp(_confirmPin);
      }
    }
  }

  void _onBackspace() {
    setState(() {
      if (_isConfirmStep) {
        if (_confirmPin.isNotEmpty) {
          _confirmPin = _confirmPin.substring(0, _confirmPin.length - 1);
        } else {
          _isConfirmStep = false;
        }
      } else if (_firstPin.isNotEmpty) {
        _firstPin = _firstPin.substring(0, _firstPin.length - 1);
      }
    });
  }

  void _saveLocalPhonePinAndOpenApp(String pin) {
    userProfile.value = userProfile.value.copyWith(pinCode: pin);
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const MainDashboard()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: YanColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DashboardBackground(),
          SafeArea(
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: YanColors.successGreen.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          '3/3-Qadam • Ilova PIN-kodi',
                          style: TextStyle(
                            color: Color(0xFF098562),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                    child: Column(
                      children: <Widget>[
                        LiquidGlassWindow(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: <Widget>[
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  color: YanColors.primaryBlue,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Icon(
                                  CupertinoIcons.circle_grid_3x3_fill,
                                  color: Colors.white,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                _isConfirmStep
                                    ? '4 xonali PIN-kodni tasdiqlang'
                                    : 'Telefon uchun 4 xonali PIN o‘rnating',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: YanColors.primaryNavy,
                                  fontSize: 20.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _isConfirmStep
                                    ? 'Ilovani ochishda ishlatiladigan 4 xonali PIN-kodni qayta kiriting'
                                    : 'Keyingi safar telefoningizda YAN360 ilovasini ochganingizda, xuddi telefon qulfi kabi faqat shu 4 xonali PIN-kod so‘raladi.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: YanColors.mutedText,
                                  fontSize: 12.6,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 18),

                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List<Widget>.generate(4, (index) {
                                  final filled = index < _currentPin.length;
                                  return AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: filled
                                          ? YanColors.primaryBlue
                                          : YanColors.lightBlue,
                                      border: Border.all(
                                        color: filled
                                            ? YanColors.primaryBlue
                                            : YanColors.border,
                                        width: 1.5,
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),

                        _PinNumericKeypad(
                          onDigitTap: _onKeyTap,
                          onBackspaceTap: _onBackspace,
                          onResetTap: () {
                            setState(() {
                              _firstPin = '';
                              _confirmPin = '';
                              _isConfirmStep = false;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PinNumericKeypad extends StatelessWidget {
  const _PinNumericKeypad({
    required this.onDigitTap,
    required this.onBackspaceTap,
    required this.onResetTap,
  });

  final ValueChanged<String> onDigitTap;
  final VoidCallback onBackspaceTap;
  final VoidCallback onResetTap;

  @override
  Widget build(BuildContext context) {
    const rows = <List<String>>[
      <String>['1', '2', '3'],
      <String>['4', '5', '6'],
      <String>['7', '8', '9'],
    ];

    return Column(
      children: <Widget>[
        ...rows.map(
          (row) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: row
                  .map(
                    (digit) => _KeypadCircleButton(
                      label: digit,
                      onTap: () => onDigitTap(digit),
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            _KeypadCircleButton(
              icon: CupertinoIcons.refresh,
              isSecondary: true,
              onTap: onResetTap,
            ),
            _KeypadCircleButton(
              label: '0',
              onTap: () => onDigitTap('0'),
            ),
            _KeypadCircleButton(
              icon: CupertinoIcons.delete_left_fill,
              isSecondary: true,
              onTap: onBackspaceTap,
            ),
          ],
        ),
      ],
    );
  }
}

class _KeypadCircleButton extends StatelessWidget {
  const _KeypadCircleButton({
    this.label,
    this.icon,
    this.isSecondary = false,
    required this.onTap,
  });

  final String? label;
  final IconData? icon;
  final bool isSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 74,
        height: 62,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSecondary ? YanColors.lightBlue : YanColors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: YanColors.border, width: 1.2),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: YanColors.primaryNavy.withValues(alpha: 0.045),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: icon != null
            ? Icon(icon, color: YanColors.primaryNavy, size: 21)
            : Text(
                label ?? '',
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// MainDashboard: Strictly 4 Sections Per Role
// ═══════════════════════════════════════════════════════════════════════════

class MainDashboard extends StatefulWidget {
  const MainDashboard({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<MainDashboard> createState() => _MainDashboardState();
}

class _MainDashboardState extends State<MainDashboard>
    with WidgetsBindingObserver {
  late int _selectedTab;
  Timer? _presenceHeartbeatTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedTab = widget.initialTab.clamp(0, 3);
    GeneratedDocumentRepository.instance.reload();
    ActivityHistoryRepository.instance.ensureInitialized();
    _YanGlobalCallCenter.instance.startGlobalListening();
    ConsultationRepository.instance.ensureInitialized();
    ContractLinkRepository.instance.ensureInitialized();
    PushNotificationService.instance.syncCurrentUserToken();
    YanRoleDataCatalog.refreshRegisteredLawyers =
        fetchRegisteredLawyersFromSupabase;
    fetchRegisteredLawyersFromSupabase();
    _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: true);
    E2eeService.instance.ensureInitialized();
    YanUnreadChatTracker.instance.startListening();
    _presenceHeartbeatTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: true),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: true);
      YanUnreadChatTracker.instance.refresh();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.inactive) {
      _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: false);
    }
  }

  @override
  void dispose() {
    _presenceHeartbeatTimer?.cancel();
    YanUnreadChatTracker.instance.stopListening();
    WidgetsBinding.instance.removeObserver(this);
    _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: false);
    super.dispose();
  }

  List<_EnterpriseNavItem> _enterpriseNavItemsForRole(UserRole role) {
    switch (role) {
      case UserRole.oddiy:
      case UserRole.mijoz:
        return const <_EnterpriseNavItem>[
          _EnterpriseNavItem(
            CupertinoIcons.house,
            CupertinoIcons.house_fill,
            'Bosh sahifa',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.doc_text,
            CupertinoIcons.doc_text_fill,
            'Arizalarim',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.building_2_fill,
            CupertinoIcons.building_2_fill,
            'Advokatxona',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.person_crop_circle,
            CupertinoIcons.person_crop_circle_fill,
            'Profil',
          ),
        ];
      case UserRole.advokat:
        return const <_EnterpriseNavItem>[
          _EnterpriseNavItem(
            CupertinoIcons.house,
            CupertinoIcons.house_fill,
            'Bosh sahifa',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.doc_text,
            CupertinoIcons.doc_checkmark_fill,
            'Shartnomalar',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.person_2,
            CupertinoIcons.person_2_fill,
            'Mijozlar',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.person_crop_circle,
            CupertinoIcons.person_crop_circle_fill,
            'Profil',
          ),
        ];
      case UserRole.yordamchi:
        return const <_EnterpriseNavItem>[
          _EnterpriseNavItem(
            CupertinoIcons.house,
            CupertinoIcons.house_fill,
            'Bosh sahifa',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.checkmark_rectangle,
            CupertinoIcons.checkmark_rectangle_fill,
            'Vazifalar',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.person_2,
            CupertinoIcons.person_2_fill,
            'Mijozlar',
          ),
          _EnterpriseNavItem(
            CupertinoIcons.person_crop_circle,
            CupertinoIcons.person_crop_circle_fill,
            'Profil',
          ),
        ];
    }
  }

  Widget _buildActiveScreen(UserProfileData profile) {
    final role = profile.roleType;
    if (_selectedTab == 3) {
      return ProfilPage(
        key: const ValueKey<String>('tab-profil'),
        onOpenAdvokatxona: () => setState(() => _selectedTab = 2),
      );
    }

    switch (role) {
      case UserRole.oddiy:
      case UserRole.mijoz:
        if (_selectedTab == 0) {
          return BoshSahifaPage(
            key: const ValueKey<String>('client-home'),
            onOpenAdvokatxona: () => setState(() => _selectedTab = 2),
          );
        }
        if (_selectedTab == 1) {
          return _ArizalarimRoleView(
            key: const ValueKey<String>('client-arizalarim'),
            profile: profile,
          );
        }
        return _AdvokatxonaDirectoryPage(
          key: const ValueKey<String>('client-advokatxona'),
          profile: profile,
          isMijozMode: false,
        );

      case UserRole.advokat:
        if (_selectedTab == 0) {
          return _AdvokatHomeRoleView(
            key: const ValueKey<String>('advokat-home'),
            profile: profile,
            onOpenContracts: () => setState(() => _selectedTab = 1),
            onOpenClients: () => setState(() => _selectedTab = 2),
          );
        }
        if (_selectedTab == 1) {
          return _AdvokatContractsRoleView(
            key: const ValueKey<String>('advokat-contracts'),
            profile: profile,
          );
        }
        return _ClientsDirectoryRoleView(
          key: const ValueKey<String>('advokat-clients'),
          profile: profile,
          isAssistantView: false,
        );

      case UserRole.yordamchi:
        if (_selectedTab == 0) {
          return const BoshSahifaPage(key: ValueKey<String>('yordamchi-home'));
        }
        if (_selectedTab == 1) {
          return _AssistantTasksRoleView(
            key: const ValueKey<String>('yordamchi-tasks'),
            profile: profile,
            onOpenClients: () => setState(() => _selectedTab = 2),
          );
        }
        return _ClientsDirectoryRoleView(
          key: const ValueKey<String>('yordamchi-clients'),
          profile: profile,
          isAssistantView: true,
        );
    }
  }

  void _showRoleSwitcherModal(BuildContext context, UserProfileData profile) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          decoration: BoxDecoration(
            color: YanColors.background,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: YanColors.border, width: 1.2),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: YanColors.primaryNavy.withValues(alpha: 0.12),
                blurRadius: 28,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: YanColors.border,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    const Icon(
                      CupertinoIcons.person_2_square_stack_fill,
                      color: YanColors.primaryBlue,
                      size: 21,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'YAN360 Rol va Kabinetni Almashtirish',
                        style: TextStyle(
                          color: YanColors.primaryNavy,
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(sheetContext),
                      child: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: YanColors.subtleText,
                        size: 24,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Har bir rol uchun 4 ta maxsus bo‘lim va imtiyozlar avtomatik moslashadi:',
                  style: TextStyle(
                    color: YanColors.mutedText,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 14),
                ...UserRole.values.where((r) => r != UserRole.mijoz).map((role) {
                  final active = profile.roleType == role;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: LiquidGlassWindow(
                      isHighlighted: active,
                      accentGlowColor: YanColors.primaryBlue,
                      padding: const EdgeInsets.all(14),
                      onTap: () {
                        userProfile.switchRole(role);
                        Navigator.pop(sheetContext);
                      },
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: active
                                  ? YanColors.primaryBlue
                                  : YanColors.lightBlue,
                            ),
                            child: Icon(
                              role.icon,
                              color: active
                                  ? YanColors.white
                                  : YanColors.primaryNavy,
                              size: 21,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Text(
                                      role.label,
                                      style: const TextStyle(
                                        color: YanColors.primaryNavy,
                                        fontSize: 14.8,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: YanColors.lightBlue,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        role.shortBadge,
                                        style: const TextStyle(
                                          color: YanColors.primaryBlue,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  role.subtitle,
                                  style: const TextStyle(
                                    color: YanColors.mutedText,
                                    fontSize: 11.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            active
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.chevron_right_circle,
                            color: active
                                ? YanColors.successGreen
                                : YanColors.subtleText,
                            size: 22,
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserProfileData>(
      valueListenable: userProfile,
      builder: (context, profile, _) {
        final navItems = _enterpriseNavItemsForRole(profile.roleType);
        final safeTab = _selectedTab.clamp(0, navItems.length - 1);
        final hasEdgeToEdgeHeader =
            ((profile.roleType == UserRole.oddiy ||
                    profile.roleType == UserRole.mijoz) &&
                safeTab == 2) ||
            (profile.roleType == UserRole.advokat &&
                (safeTab == 1 || safeTab == 2)) ||
            (profile.roleType == UserRole.yordamchi && safeTab == 2);

        return Scaffold(
          backgroundColor: _AdvokatPalette.mainBackground,
          body: Stack(
            children: <Widget>[
              const DashboardBackground(),
              SafeArea(
                top: !hasEdgeToEdgeHeader,
                bottom: false,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeIn,
                  child: _buildActiveScreen(profile),
                ),
              ),
            ],
          ),
          bottomNavigationBar: _EnterpriseBottomNavBar(
            selectedIndex: safeTab,
            items: navItems,
            onSelected: (index) {
              setState(() => _selectedTab = index);
              if (index == 1 || index == 2) {
                YanUnreadChatTracker.instance.refresh();
              }
            },
          ),
        );
      },
    );
  }
}

class _EnterpriseNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const _EnterpriseNavItem(this.icon, this.activeIcon, this.label);
}

class _EnterpriseBottomNavBar extends StatelessWidget {
  final int selectedIndex;
  final List<_EnterpriseNavItem> items;
  final ValueChanged<int> onSelected;

  const _EnterpriseBottomNavBar({
    required this.selectedIndex,
    required this.items,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        border: Border(
          top: BorderSide(color: _AdvokatPalette.divider, width: 1),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Color(0x0D142033),
            blurRadius: 12,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Row(
            children: List<Widget>.generate(items.length, (i) {
              final item = items[i];
              final isSelected = i == selectedIndex;
              return Expanded(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelected(i),
                    borderRadius: BorderRadius.circular(14),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(
                        vertical: 7,
                        horizontal: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? _AdvokatPalette.primaryBlue
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            isSelected ? item.activeIcon : item.icon,
                            size: 20,
                            color: isSelected
                                ? Colors.white
                                : _AdvokatPalette.secondaryText,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : _AdvokatPalette.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _RoleQuickStatusBar extends StatelessWidget {
  const _RoleQuickStatusBar({
    required this.profile,
    required this.onSwitchRoleTap,
  });

  final UserProfileData profile;
  final VoidCallback onSwitchRoleTap;

  @override
  Widget build(BuildContext context) {
    final role = profile.roleType;
    return GestureDetector(
      onTap: onSwitchRoleTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white, width: 1.3),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: YanColors.primaryNavy.withValues(alpha: 0.05),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
              decoration: BoxDecoration(
                color: YanColors.lightBlue,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: YanColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(role.icon, size: 13.5, color: YanColors.primaryBlue),
                  const SizedBox(width: 5),
                  Text(
                    role.shortBadge,
                    style: const TextStyle(
                      color: YanColors.primaryNavy,
                      fontSize: 10.2,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(width: 1, height: 16, color: YanColors.border),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                profile.subscriptionStatusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 11.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
              decoration: BoxDecoration(
                color: YanColors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: YanColors.border),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    CupertinoIcons.arrow_2_squarepath,
                    size: 12.5,
                    color: YanColors.primaryNavy,
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Rol',
                    style: TextStyle(
                      color: YanColors.primaryNavy,
                      fontSize: 11.0,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ADVOKATXONA / ADVOKATIM Page — Shows ONLY Real Officially Registered Advocates
// Fetched Live from Supabase `public.profiles` (`where role = 'advocate'`)
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// Live Unread Chat Message Tracker (Per-Sender & Total Unread Counts)
// Backed by participant-only RLS `public.chat_messages` + Supabase Realtime
// ═══════════════════════════════════════════════════════════════════════════

class YanUnreadChatTracker {
  YanUnreadChatTracker._();
  static final YanUnreadChatTracker instance = YanUnreadChatTracker._();

  final ValueNotifier<Map<String, int>> unreadBySender =
      ValueNotifier<Map<String, int>>(const <String, int>{});
  final ValueNotifier<Map<String, String>> senderNames =
      ValueNotifier<Map<String, String>>(const <String, String>{});

  RealtimeChannel? _channel;
  String? _subscribedUserId;
  String? _activeOpenPeerNormId;
  Timer? _pollTimer;
  Timer? _debounceTimer;
  bool _isRefreshing = false;

  String _normId(String raw) =>
      _YanE2eeCryptoEngine.normalizeParticipantId(raw);

  int countForSender(String senderId) {
    final key = _normId(senderId);
    if (key.isEmpty) return 0;
    return unreadBySender.value[key] ?? 0;
  }

  int get totalUnread =>
      unreadBySender.value.values.fold<int>(0, (sum, c) => sum + c);

  static String formatCount(int count) {
    if (count <= 0) return '';
    return count > 99 ? '99+' : '$count';
  }

  void setActiveChatPeer(String? peerId) {
    _activeOpenPeerNormId =
        (peerId == null || peerId.trim().isEmpty) ? null : _normId(peerId);
  }

  void startListening() {
    final uid = Supabase.instance.client.auth.currentUser?.id ?? '';
    if (uid.isEmpty) return;

    if (_subscribedUserId != uid || _channel == null) {
      _removeChannel();
      _subscribedUserId = uid;
      try {
        final ch = Supabase.instance.client
            .channel('yan_unread_inbox_$uid')
            .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'chat_messages',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'receiver_id',
                value: uid,
              ),
              callback: (payload) {
                _handleRealtimeInsert(payload.newRecord);
              },
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'chat_messages',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'receiver_id',
                value: uid,
              ),
              callback: (_) {
                _scheduleRefresh();
              },
            )
            .subscribe();
        _channel = ch;
      } catch (e) {
        debugPrint('Unread chat realtime subscribe warning: $e');
      }
    }

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => refresh(),
    );

    refresh();
  }

  void stopListening() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _removeChannel();
    _subscribedUserId = null;
    _activeOpenPeerNormId = null;
  }

  void clearAll() {
    stopListening();
    unreadBySender.value = const <String, int>{};
    senderNames.value = const <String, String>{};
  }

  void _removeChannel() {
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        Supabase.instance.client.removeChannel(ch);
      } catch (_) {}
    }
  }

  void _handleRealtimeInsert(Map<String, dynamic> record) {
    final isSeen = record['is_seen'] == true;
    if (isSeen) return;
    final senderRaw = (record['sender_id']?.toString() ?? '').trim();
    if (senderRaw.isEmpty) return;
    final normSender = _normId(senderRaw);
    if (normSender.isEmpty) return;

    // Ignore incoming messages for the chat room currently open in foreground
    if (_activeOpenPeerNormId != null && _activeOpenPeerNormId == normSender) {
      return;
    }

    final nextCounts = Map<String, int>.from(unreadBySender.value);
    nextCounts[normSender] = (nextCounts[normSender] ?? 0) + 1;
    unreadBySender.value = Map<String, int>.unmodifiable(nextCounts);

    final senderName = (record['sender_name']?.toString() ?? '').trim();
    if (senderName.isNotEmpty) {
      final nextNames = Map<String, String>.from(senderNames.value);
      nextNames[normSender] = senderName;
      senderNames.value = Map<String, String>.unmodifiable(nextNames);
    }

    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 650), () {
      refresh();
    });
  }

  Future<void> refresh() async {
    if (_isRefreshing) return;
    final uid = Supabase.instance.client.auth.currentUser?.id ?? '';
    if (uid.isEmpty) {
      if (unreadBySender.value.isNotEmpty) {
        unreadBySender.value = const <String, int>{};
      }
      return;
    }

    _isRefreshing = true;
    try {
      final rows = await Supabase.instance.client
          .from('chat_messages')
          .select('sender_id, sender_name')
          .eq('receiver_id', uid)
          .eq('is_seen', false)
          .limit(500);

      final counts = <String, int>{};
      final names = Map<String, String>.from(senderNames.value);

      for (final raw in rows) {
        if (raw is! Map) continue;
        final senderRaw = (raw['sender_id']?.toString() ?? '').trim();
        if (senderRaw.isEmpty) continue;
        final normSender = _normId(senderRaw);
        if (normSender.isEmpty) continue;
        if (_activeOpenPeerNormId != null &&
            _activeOpenPeerNormId == normSender) {
          continue;
        }
        counts[normSender] = (counts[normSender] ?? 0) + 1;
        final sName = (raw['sender_name']?.toString() ?? '').trim();
        if (sName.isNotEmpty) {
          names[normSender] = sName;
        }
      }

      unreadBySender.value = Map<String, int>.unmodifiable(counts);
      senderNames.value = Map<String, String>.unmodifiable(names);
    } catch (_) {
      // Keep last known counts on transient network errors
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> markSenderAsRead(String senderId) async {
    final normSender = _normId(senderId);
    if (normSender.isEmpty) return;

    if (unreadBySender.value.containsKey(normSender)) {
      final nextCounts = Map<String, int>.from(unreadBySender.value);
      nextCounts.remove(normSender);
      final frozen = Map<String, int>.unmodifiable(nextCounts);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unreadBySender.value = frozen;
      });
    }

    final uid = Supabase.instance.client.auth.currentUser?.id ?? '';
    final cleanSender = senderId.trim();
    if (uid.isEmpty || cleanSender.isEmpty) return;

    final uuidRe = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    if (!uuidRe.hasMatch(uid) || !uuidRe.hasMatch(cleanSender)) return;

    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      await Supabase.instance.client
          .from('chat_messages')
          .update(<String, dynamic>{'is_seen': true, 'seen_at': nowIso})
          .eq('receiver_id', uid)
          .eq('sender_id', cleanSender)
          .eq('is_seen', false);
    } catch (_) {}
  }
}

class UnreadCountBadge extends StatelessWidget {
  const UnreadCountBadge({
    super.key,
    required this.count,
    this.compact = false,
    this.borderColor = Colors.white,
    this.backgroundColor = const Color(0xFFEF4444),
  });

  final int count;
  final bool compact;
  final Color borderColor;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final label = YanUnreadChatTracker.formatCount(count);
    final minSize = compact ? 18.0 : 21.0;
    final horizontalPad = count > 9 ? (compact ? 5.0 : 6.0) : (compact ? 4.0 : 5.0);
    final fontSize = compact ? 10.2 : 11.2;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
        child: child,
      ),
      child: count <= 0
          ? const SizedBox.shrink(key: ValueKey<String>('empty'))
          : Container(
              key: ValueKey<String>('badge-$label'),
              constraints: BoxConstraints(
                minWidth: minSize,
                minHeight: minSize,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPad,
                vertical: 2.5,
              ),
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: borderColor,
                  width: compact ? 1.5 : 1.8,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: backgroundColor.withValues(alpha: 0.34),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                  letterSpacing: -0.2,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
    );
  }
}

enum _LawyerSortMode { recommended, highestRated, experienced, all }

class _AdvokatPalette {
  const _AdvokatPalette._();
  static const Color primaryNavy = Color(0xFF142E50);
  static const Color primaryBlue = YanColors.primaryBlue;
  static const Color successGreen = Color(0xFF16A36A);
  static const Color warningAmber = Color(0xFFE99A25);
  static const Color errorRed = Color(0xFFDC5353);
  static const Color mainBackground = Color(0xFFF4F7FB);
  static const Color cardBackground = Color(0xFFFFFFFF);
  static const Color primaryText = Color(0xFF142033);
  static const Color secondaryText = Color(0xFF64748B);
  static const Color divider = Color(0xFFE2E8F0);
  static const Color softBlue = Color(0xFFEFF6FF);
  static const Color softGreen = Color(0xFFECFDF5);
  static const Color softAmber = Color(0xFFFFFBEB);
  static const Color softRed = Color(0xFFFEF2F2);
  static const Color inactivePill = Color(0xFFEEF2F7);
}

class _AdvokatxonaDirectoryPage extends StatefulWidget {
  const _AdvokatxonaDirectoryPage({
    super.key,
    required this.profile,
    required this.isMijozMode,
  });

  final UserProfileData profile;
  final bool isMijozMode;

  @override
  State<_AdvokatxonaDirectoryPage> createState() =>
      _AdvokatxonaDirectoryPageState();
}

class _AdvokatxonaDirectoryPageState extends State<_AdvokatxonaDirectoryPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedRegion = 'Barchasi';
  final Set<String> _selectedSpecializations = <String>{};
  int _minExperienceYears = 0;
  double _minRating = 0.0;
  bool _onlyOnline = false;
  int _maxPriceUzs = 0; // 0 = Barchasi
  _LawyerSortMode _sortMode = _LawyerSortMode.recommended;
  bool _isLoadingAdvocates = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _fetchRealAdvocatesFromSupabase();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Queries Supabase `public.profiles` for ONLY officially registered advocates
  /// (`role = 'advocate'`). Zero fake accounts!
  Future<void> _fetchRealAdvocatesFromSupabase() async {
    if (mounted) {
      setState(() {
        _isLoadingAdvocates = true;
        _loadError = null;
      });
    }
    try {
      await Future.wait<void>(<Future<void>>[
        fetchRegisteredLawyersFromSupabase(),
        YanUnreadChatTracker.instance.refresh(),
      ]);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Advokatlar ro‘yxatini yuklab bo‘lmadi. Qaytadan urinib ko‘ring.';
        });
      }
    } finally {
      if (mounted) setState(() => _isLoadingAdvocates = false);
    }
  }

  int get _activeFilterCount {
    var count = 0;
    if (_selectedRegion != 'Barchasi') count++;
    if (_selectedSpecializations.isNotEmpty) {
      count += _selectedSpecializations.length;
    }
    if (_minExperienceYears > 0) count++;
    if (_minRating > 0) count++;
    if (_onlyOnline) count++;
    if (_maxPriceUzs > 0) count++;
    return count;
  }

  bool get _hasAnyFilterOrSearch =>
      _activeFilterCount > 0 || _searchQuery.trim().isNotEmpty;

  void _resetAllFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedRegion = 'Barchasi';
      _selectedSpecializations.clear();
      _minExperienceYears = 0;
      _minRating = 0.0;
      _onlyOnline = false;
      _maxPriceUzs = 0;
      _sortMode = _LawyerSortMode.all;
    });
  }

  String _normFilterText(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('`', "'")
        .replaceAll('ʻ', "'");
  }

  bool _isAllFieldsAdvocate(String normalizedSpec) {
    return normalizedSpec.contains('barcha sohalar') ||
        normalizedSpec.contains('barchasi') ||
        normalizedSpec == 'barcha' ||
        normalizedSpec.split(',').any((part) => part.trim() == 'barcha');
  }

  List<LawyerDirectoryProfile> get _sortedLawyers {
    final normRegion = _normFilterText(_selectedRegion);
    final normQuery = _normFilterText(_searchQuery);

    final list = YanRoleDataCatalog.registeredLawyers.value.where((lawyer) {
      final advRegion = _normFilterText(lawyer.region);
      final advSpec = _normFilterText(lawyer.specialization);
      final advName = _normFilterText(lawyer.fullName);
      final advBio = _normFilterText(lawyer.bio);
      final advLicense = _normFilterText(lawyer.licenseNumber);
      final advTitle = _normFilterText(lawyer.title);

      final searchOk = normQuery.isEmpty ||
          advName.contains(normQuery) ||
          advSpec.contains(normQuery) ||
          advRegion.contains(normQuery) ||
          advBio.contains(normQuery) ||
          advLicense.contains(normQuery) ||
          advTitle.contains(normQuery);

      final regionOk = _selectedRegion == 'Barchasi' ||
          advRegion == normRegion ||
          advRegion.contains(normRegion);

      final specOk = _selectedSpecializations.isEmpty ||
          _isAllFieldsAdvocate(advSpec) ||
          _selectedSpecializations.any((selected) {
            final normSel = _normFilterText(selected);
            return normSel.isNotEmpty && advSpec.contains(normSel);
          });

      final expOk = lawyer.experienceYears >= _minExperienceYears;
      final ratingOk = _minRating <= 0 || lawyer.rating >= _minRating;
      final onlineOk = !_onlyOnline || lawyer.isOnline;
      final priceOk = _maxPriceUzs <= 0 ||
          lawyer.consultationPriceUzs <= _maxPriceUzs;

      return searchOk &&
          regionOk &&
          specOk &&
          expOk &&
          ratingOk &&
          onlineOk &&
          priceOk;
    }).toList();

    switch (_sortMode) {
      case _LawyerSortMode.recommended:
        list.sort((a, b) => b.rankingScore.compareTo(a.rankingScore));
      case _LawyerSortMode.highestRated:
        list.sort((a, b) {
          final cmp = b.rating.compareTo(a.rating);
          return cmp != 0 ? cmp : b.feedbackCount.compareTo(a.feedbackCount);
        });
      case _LawyerSortMode.experienced:
        list.sort((a, b) {
          final cmp = b.experienceYears.compareTo(a.experienceYears);
          return cmp != 0 ? cmp : b.rating.compareTo(a.rating);
        });
      case _LawyerSortMode.all:
        list.sort((a, b) => a.fullName.compareTo(b.fullName));
    }
    return list;
  }

  String get _sectionHeading {
    if (_searchQuery.trim().isNotEmpty) return 'Qidiruv natijalari';
    switch (_sortMode) {
      case _LawyerSortMode.recommended:
        return 'Tavsiya etilgan advokatlar';
      case _LawyerSortMode.highestRated:
        return 'Yuqori reytingli advokatlar';
      case _LawyerSortMode.experienced:
        return 'Tajribali advokatlar';
      case _LawyerSortMode.all:
        return 'Barcha advokatlar';
    }
  }

  void _openNotificationsSheet(
    List<AdvocateClientLink> activeLinks,
    List<ConsultationBooking> activeBookings,
    Map<String, int> unreadMap,
  ) {
    final unreadEntries = unreadMap.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x660B1F3A),
      builder: (sheetCtx) {
        return Container(
          decoration: const BoxDecoration(
            color: _AdvokatPalette.cardBackground,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _AdvokatPalette.divider,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Bildirishnomalar va holat',
                          style: TextStyle(
                            color: _AdvokatPalette.primaryNavy,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _fetchRealAdvocatesFromSupabase();
                        },
                        icon: const Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: _AdvokatPalette.primaryBlue,
                        ),
                        label: const Text(
                          'Yangilash',
                          style: TextStyle(
                            color: _AdvokatPalette.primaryBlue,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (unreadEntries.isEmpty &&
                      activeLinks.isEmpty &&
                      activeBookings.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _AdvokatPalette.mainBackground,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _AdvokatPalette.divider),
                      ),
                      child: const Row(
                        children: <Widget>[
                          Icon(
                            Icons.notifications_none_rounded,
                            color: _AdvokatPalette.secondaryText,
                            size: 20,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Hozircha faol shartnoma yoki band qilingan konsultatsiya bildirishnomalari yo‘q.',
                              style: TextStyle(
                                color: _AdvokatPalette.secondaryText,
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...<Widget>[
                    ...unreadEntries.map((entry) {
                      final senderNormId = entry.key;
                      final count = entry.value;
                      final matchedLawyer = YanRoleDataCatalog
                          .registeredLawyers
                          .value
                          .where(
                            (a) => YanRoleDataCatalog.isSameParticipant(
                              a.id,
                              senderNormId,
                            ),
                          )
                          .firstOrNull;
                      final matchedLink = activeLinks
                          .where(
                            (l) => YanRoleDataCatalog.isSameParticipant(
                              l.advocateId,
                              senderNormId,
                            ),
                          )
                          .firstOrNull;
                      final fallbackName =
                          YanUnreadChatTracker.instance.senderNames.value[senderNormId] ??
                              matchedLink?.advocateName ??
                              'Advokat';
                      final displayName = matchedLawyer?.fullName ??
                          (fallbackName.trim().isEmpty
                              ? 'Advokat'
                              : fallbackName.trim());
                      final peerToOpen = matchedLawyer ??
                          LawyerDirectoryProfile(
                            id: matchedLink?.advocateId ?? senderNormId,
                            fullName: displayName,
                            title: 'Rasmiy Advokat',
                            region: 'Toshkent shahri',
                            specialization: 'Yuridik yordam',
                            experienceYears: 5,
                            rating: 5.0,
                            feedbackCount: 1,
                            wonCasesCount: 0,
                            consultationPriceUzs: 99000,
                            contractMonthlyNote: 'YAN360 Advokati',
                            licenseNumber: 'Tasdiqlangan',
                            phone: '+998',
                            assistantName: '-',
                            assistantRole: '',
                            assistantPhone: '',
                            bio: 'YAN360 rasmiy advokati.',
                            feedbacks: const <LawyerFeedbackItem>[],
                          );
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              Navigator.pop(sheetCtx);
                              _openLawyerChatPage(peerToOpen);
                            },
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: _AdvokatPalette.primaryBlue
                                      .withValues(alpha: 0.28),
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: _AdvokatPalette.primaryBlue
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.chat_bubble_rounded,
                                      color: _AdvokatPalette.primaryBlue,
                                      size: 18,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _AdvokatPalette.primaryNavy,
                                            fontSize: 13.8,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '$count ta o‘qilmagan yangi xabar',
                                          style: const TextStyle(
                                            color: _AdvokatPalette.primaryBlue,
                                            fontSize: 12.2,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  UnreadCountBadge(
                                    count: count,
                                    compact: true,
                                    borderColor: const Color(0xFFEFF6FF),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: _AdvokatPalette.primaryBlue,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                    ...activeLinks.map(
                      (link) => Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _AdvokatPalette.successGreen.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.verified_user_rounded,
                              color: _AdvokatPalette.successGreen,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Faol shartnoma: ${link.advocateName.isEmpty ? "Shaxsiy Advokat" : link.advocateName}',
                                    style: const TextStyle(
                                      color: _AdvokatPalette.primaryText,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    'Rasmiy shartnoma faol — chat va ish jildi ochiq.',
                                    style: TextStyle(
                                      color: _AdvokatPalette.secondaryText,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ...activeBookings.map(
                      (b) => Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _AdvokatPalette.mainBackground,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _AdvokatPalette.divider),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.event_available_rounded,
                              color: _AdvokatPalette.primaryBlue,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Konsultatsiya: ${b.advocateName}',
                                    style: const TextStyle(
                                      color: _AdvokatPalette.primaryText,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    b.advocateSpecialization.isEmpty
                                        ? 'Yuridik maslahat'
                                        : b.advocateSpecialization,
                                    style: const TextStyle(
                                      color: _AdvokatPalette.secondaryText,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openCollapsedFilterSheet() {
    final regionSearchCtrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x660B1F3A),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            final query = _normFilterText(regionSearchCtrl.text);
            final visibleRegions = query.isEmpty
                ? YanRoleDataCatalog.regions
                : YanRoleDataCatalog.regions
                      .where((r) => _normFilterText(r).contains(query))
                      .toList();

            final regionBadge = _selectedRegion == 'Barchasi'
                ? 'Barchasi'
                : '1 ta tanlangan';
            final specBadge = _selectedSpecializations.isEmpty
                ? 'Barchasi'
                : '${_selectedSpecializations.length} ta tanlangan';
            final expBadge = _minExperienceYears == 0
                ? 'Barchasi'
                : '$_minExperienceYears+ yil';
            final ratingBadge = _minRating <= 0
                ? 'Barchasi'
                : '${_minRating.toStringAsFixed(1)}+';
            final priceBadge = _maxPriceUzs <= 0
                ? 'Barchasi'
                : '${(_maxPriceUzs / 1000).round()} minggacha';
            final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;

            return Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFFAFBFD),
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                        child: Column(
                          children: <Widget>[
                            Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: _AdvokatPalette.divider,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: _AdvokatPalette.primaryBlue,
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.slider_horizontal_3,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        'Advokatlarni Saralash Filtrlari',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _AdvokatPalette.primaryNavy,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Hudud, soha, tajriba, reyting va narx bo‘yicha',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _AdvokatPalette.secondaryText,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () {
                                    regionSearchCtrl.clear();
                                    setModalState(() {
                                      _selectedRegion = 'Barchasi';
                                      _selectedSpecializations.clear();
                                      _minExperienceYears = 0;
                                      _minRating = 0.0;
                                      _onlyOnline = false;
                                      _maxPriceUzs = 0;
                                    });
                                    setState(() {});
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: _AdvokatPalette.divider,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          Icons.refresh_rounded,
                                          size: 14,
                                          color: _AdvokatPalette.primaryBlue,
                                        ),
                                        SizedBox(width: 4),
                                        Text(
                                          'Tozalash',
                                          style: TextStyle(
                                            color: _AdvokatPalette.primaryBlue,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: _AdvokatPalette.divider),

                      Flexible(
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              // 1. Hudud
                              _FilterSectionHeader(
                                icon: Icons.location_on_outlined,
                                title: 'Hudud',
                                subtitle: 'Advokat joylashgan hududni tanlang',
                                badgeText: regionBadge,
                              ),
                              const SizedBox(height: 12),
                              _FilterSearchField(
                                controller: regionSearchCtrl,
                                hintText: 'Hududni qidirish...',
                                onChanged: (_) => setModalState(() {}),
                                onClear: () {
                                  regionSearchCtrl.clear();
                                  setModalState(() {});
                                },
                              ),
                              const SizedBox(height: 12),
                              if (visibleRegions.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 8),
                                  child: Text(
                                    'Hudud topilmadi',
                                    style: TextStyle(
                                      color: _AdvokatPalette.secondaryText,
                                      fontSize: 13,
                                    ),
                                  ),
                                )
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: visibleRegions.map((region) {
                                    final active = _selectedRegion == region;
                                    return _FilterChipPill(
                                      label: region,
                                      active: active,
                                      onTap: () {
                                        setModalState(
                                          () => _selectedRegion = region,
                                        );
                                        setState(() {});
                                      },
                                    );
                                  }).toList(),
                                ),
                              const SizedBox(height: 18),
                              const Divider(
                                height: 1,
                                color: _AdvokatPalette.divider,
                              ),
                              const SizedBox(height: 16),

                              // 2. Mutaxassislik
                              _FilterSectionHeader(
                                icon: Icons.balance_rounded,
                                title: 'Mutaxassislik',
                                subtitle: 'Ixtisoslashgan sohalarni tanlang',
                                badgeText: specBadge,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: YanRoleDataCatalog.specializations
                                    .map((spec) {
                                      final isAll = spec == 'Barchasi';
                                      final active = isAll
                                          ? _selectedSpecializations.isEmpty
                                          : _selectedSpecializations.contains(
                                              spec,
                                            );
                                      return _FilterChipPill(
                                        label: spec,
                                        active: active,
                                        onTap: () {
                                          setModalState(() {
                                            if (isAll) {
                                              _selectedSpecializations.clear();
                                            } else if (_selectedSpecializations
                                                .contains(spec)) {
                                              _selectedSpecializations.remove(
                                                spec,
                                              );
                                            } else {
                                              _selectedSpecializations.add(
                                                spec,
                                              );
                                            }
                                          });
                                          setState(() {});
                                        },
                                      );
                                    })
                                    .toList(),
                              ),
                              const SizedBox(height: 18),
                              const Divider(
                                height: 1,
                                color: _AdvokatPalette.divider,
                              ),
                              const SizedBox(height: 16),

                              // 3. Ish tajribasi
                              _FilterSectionHeader(
                                icon: Icons.work_outline_rounded,
                                title: 'Ish tajribasi',
                                subtitle: 'Kamida ish stajini tanlang',
                                badgeText: expBadge,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <int>[0, 1, 3, 5, 10].map((years) {
                                  final active = _minExperienceYears == years;
                                  return _FilterChipPill(
                                    label: years == 0
                                        ? 'Barchasi'
                                        : '$years+ yil',
                                    active: active,
                                    onTap: () {
                                      setModalState(
                                        () => _minExperienceYears = years,
                                      );
                                      setState(() {});
                                    },
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 18),
                              const Divider(
                                height: 1,
                                color: _AdvokatPalette.divider,
                              ),
                              const SizedBox(height: 16),

                              // 4. Reyting
                              _FilterSectionHeader(
                                icon: Icons.star_outline_rounded,
                                title: 'Reyting',
                                subtitle: 'Minimal o‘rtacha bahoni tanlang',
                                badgeText: ratingBadge,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <double>[0.0, 4.0, 4.5, 4.8].map((r) {
                                  final active = _minRating == r;
                                  return _FilterChipPill(
                                    label: r == 0.0
                                        ? 'Barchasi'
                                        : '${r.toStringAsFixed(1)}+ ★',
                                    active: active,
                                    onTap: () {
                                      setModalState(() => _minRating = r);
                                      setState(() {});
                                    },
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 18),
                              const Divider(
                                height: 1,
                                color: _AdvokatPalette.divider,
                              ),
                              const SizedBox(height: 14),

                              // 5. Onlayn maslahat
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _onlyOnline
                                        ? _AdvokatPalette.successGreen
                                              .withValues(alpha: 0.45)
                                        : _AdvokatPalette.divider,
                                  ),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: _onlyOnline
                                            ? const Color(0xFFECFDF5)
                                            : _AdvokatPalette.mainBackground,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        Icons.wifi_tethering_rounded,
                                        size: 18,
                                        color: _onlyOnline
                                            ? _AdvokatPalette.successGreen
                                            : _AdvokatPalette.secondaryText,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    const Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            'Onlayn maslahat',
                                            style: TextStyle(
                                              color:
                                                  _AdvokatPalette.primaryText,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          SizedBox(height: 1),
                                          Text(
                                            'Faqat hozir onlayn bo‘lgan advokatlar',
                                            style: TextStyle(
                                              color:
                                                  _AdvokatPalette.secondaryText,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch.adaptive(
                                      value: _onlyOnline,
                                      activeColor: _AdvokatPalette.successGreen,
                                      onChanged: (v) {
                                        setModalState(() => _onlyOnline = v);
                                        setState(() {});
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 18),
                              const Divider(
                                height: 1,
                                color: _AdvokatPalette.divider,
                              ),
                              const SizedBox(height: 16),

                              // 6. Narx
                              _FilterSectionHeader(
                                icon: Icons.payments_outlined,
                                title: 'Narx (konsultatsiya)',
                                subtitle: 'Maksimal konsultatsiya narxi',
                                badgeText: priceBadge,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <int>[0, 100000, 200000, 500000]
                                    .map((price) {
                                      final active = _maxPriceUzs == price;
                                      return _FilterChipPill(
                                        label: price == 0
                                            ? 'Barchasi'
                                            : '${(price / 1000).round()} minggacha',
                                        active: active,
                                        onTap: () {
                                          setModalState(
                                            () => _maxPriceUzs = price,
                                          );
                                          setState(() {});
                                        },
                                      );
                                    })
                                    .toList(),
                              ),
                            ],
                          ),
                        ),
                      ),

                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          border: Border(
                            top: BorderSide(color: _AdvokatPalette.divider),
                          ),
                        ),
                        child: _FilterBottomAction(
                          resultCount: _sortedLawyers.length,
                          onPressed: () {
                            FocusScope.of(sheetContext).unfocus();
                            Navigator.pop(sheetContext);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      if (mounted) setState(() {});
      Future<void>.delayed(
        const Duration(milliseconds: 450),
        regionSearchCtrl.dispose,
      );
    });
  }

  void _openLawyerProfilePage(LawyerDirectoryProfile lawyer) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LawyerDetailProfilePage(
          lawyer: lawyer,
          profile: widget.profile,
        ),
      ),
    );
  }

  Future<void> _openLawyerChatPage(
    LawyerDirectoryProfile lawyer, {
    String? initialCallMode,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: lawyer,
          profile: widget.profile,
          initialCallMode: initialCallMode,
        ),
      ),
    );
    YanUnreadChatTracker.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pinnedLawyer = YanRoleDataCatalog.byIdOrNull(
      widget.profile.contractedLawyerId,
    );
    final allLawyers = _sortedLawyers;
    final bottomSafePad = 114 + MediaQuery.paddingOf(context).bottom;

    return Container(
      color: _AdvokatPalette.mainBackground,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: ValueListenableBuilder<List<AdvocateClientLink>>(
          valueListenable: ContractLinkRepository.instance.links,
          builder: (context, allLinks, _) {
            final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
            final profileId = userProfile.value.clientId;
            final effectiveClientId = authId.isNotEmpty ? authId : profileId;
            final myLinkedAdvocates = allLinks.where((l) {
              if (!l.isActive || effectiveClientId.isEmpty) return false;
              return YanRoleDataCatalog.isSameParticipant(
                l.clientId,
                effectiveClientId,
              );
            }).toList();

            return ValueListenableBuilder<List<ConsultationBooking>>(
              valueListenable: ConsultationRepository.instance.consultations,
              builder: (context, allBookings, _) {
                final myId = authId.isNotEmpty
                    ? authId
                    : userProfile.value.clientId;
                final activeBookings = allBookings
                    .where(
                      (b) =>
                          YanRoleDataCatalog.isSameParticipant(
                            b.clientId,
                            myId,
                          ) &&
                          b.isActiveStatus &&
                          !b.isExpired(),
                    )
                    .toList()
                  ..sort((a, b) => a.slotStart.compareTo(b.slotStart));

                return ValueListenableBuilder<Map<String, int>>(
                  valueListenable:
                      YanUnreadChatTracker.instance.unreadBySender,
                  builder: (context, unreadMap, _) {
                    final totalUnreadMessages = unreadMap.values.fold<int>(
                      0,
                      (sum, c) => sum + c,
                    );
                    final hasNotifications = totalUnreadMessages > 0 ||
                        myLinkedAdvocates.isNotEmpty ||
                        activeBookings.isNotEmpty;

                    return AnnotatedRegion<SystemUiOverlayStyle>(
                      value: SystemUiOverlayStyle.dark,
                      child: Column(
                        children: <Widget>[
                          // Fixed Navy Hero Header + Search Bar + Summary Strip (does NOT scroll)
                          _LawyerPageHeader(
                            title: widget.isMijozMode
                                ? 'Advokatim va Advokatxona'
                                : 'Shaxsiy Advokatlar',
                            subtitle: 'O‘zingizga mos advokatni toping',
                            lawyerCount: allLawyers.length,
                            contextTag: _selectedRegion == 'Barchasi'
                                ? 'Rasmiy ro‘yxatdan o‘tgan advokatlar'
                                : _selectedRegion,
                            isLoading: _isLoadingAdvocates,
                            activeFilterCount: _activeFilterCount,
                            hasNotifications: hasNotifications,
                            unreadMessageCount: totalUnreadMessages,
                            searchController: _searchController,
                            onSearchChanged: (value) =>
                                setState(() => _searchQuery = value),
                            onSearchClear: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            onNotificationTap: () => _openNotificationsSheet(
                              myLinkedAdvocates,
                              activeBookings,
                              unreadMap,
                            ),
                        onRefresh: _fetchRealAdvocatesFromSupabase,
                        onFilterTap: _openCollapsedFilterSheet,
                      ),
                      const SizedBox(height: 6),

                      // Only the content below the fixed header scrolls smoothly
                      Expanded(
                        child: ClipRect(
                          child: RefreshIndicator(
                            color: _AdvokatPalette.primaryBlue,
                            backgroundColor: Colors.white,
                            onRefresh: _fetchRealAdvocatesFromSupabase,
                            child: CustomScrollView(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              slivers: <Widget>[
                      // 1. Scrollable content starts here

                      // 2. Personal Lawyer Card(s) — Active Official Contract
                      if (myLinkedAdvocates.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              children: myLinkedAdvocates.map((link) {
                                final matchedAdv = YanRoleDataCatalog
                                    .registeredLawyers
                                    .value
                                    .where(
                                      (a) => YanRoleDataCatalog
                                          .isSameParticipant(
                                            a.id,
                                            link.advocateId,
                                          ),
                                    )
                                    .firstOrNull;
                                final advPeer = matchedAdv ??
                                    LawyerDirectoryProfile(
                                      id: link.advocateId,
                                      fullName: link.advocateName.isEmpty
                                          ? 'Shaxsiy Advokat'
                                          : link.advocateName,
                                      title: 'Shaxsiy Advokat • Shartnoma faol',
                                      region: 'Toshkent shahri',
                                      specialization: 'Shaxsiy huquqiy himoya',
                                      experienceYears: 5,
                                      rating: 5.0,
                                      feedbackCount: 1,
                                      wonCasesCount: 9,
                                      consultationPriceUzs: 99000,
                                      contractMonthlyNote:
                                          'Rasmiy shartnoma asosida',
                                      licenseNumber: 'Tasdiqlangan',
                                      phone: '+998',
                                      assistantName: '-',
                                      assistantRole: '',
                                      assistantPhone: '',
                                      bio:
                                          'Siz bilan rasmiy shartnoma orqali bog‘langan shaxsiy advokat.',
                                      feedbacks: const <LawyerFeedbackItem>[],
                                    );
                                final personalUnread =
                                    YanUnreadChatTracker.instance
                                        .countForSender(link.advocateId);
                                return PersonalLawyerCard(
                                  link: link,
                                  lawyer: advPeer,
                                  unreadCount: personalUnread,
                                  onProfileTap: () =>
                                      _openLawyerProfilePage(advPeer),
                                  onOpenChat: () =>
                                      _openLawyerChatPage(advPeer),
                                  onStartCall: (isVideo) => _openLawyerChatPage(
                                    advPeer,
                                    initialCallMode:
                                        isVideo ? 'video' : 'audio',
                                  ),
                                  onOpenCaseFolder: () =>
                                      CaseFolderPage.openFromLink(
                                        context,
                                        linkId: link.id,
                                        advocateId: link.advocateId,
                                        clientId: link.clientId,
                                        clientName: link.clientName,
                                      ),
                                  onOpenProgress: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => CaseProgressStepperPage(
                                          advocateId: link.advocateId,
                                          clientId: link.clientId,
                                          peerName: advPeer.fullName,
                                          isAdvocate: false,
                                        ),
                                      ),
                                    );
                                  },
                                );
                              }).toList(),
                            ),
                          ),
                        ),

                      // 3. Active Booked Consultations Banner
                      if (activeBookings.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.push_pin_rounded,
                                      size: 14,
                                      color: _AdvokatPalette.primaryBlue,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'BAND QILINGAN KONSULTATSIYALAR',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: _AdvokatPalette.primaryBlue,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ...activeBookings.map((booking) {
                                  return _PinnedConsultationBannerCard(
                                    booking: booking,
                                    isAdvocateView: false,
                                    onOpenChat: () {
                                      final matchedAdv = YanRoleDataCatalog
                                          .registeredLawyers
                                          .value
                                          .where(
                                            (a) => YanRoleDataCatalog
                                                .isSameParticipant(
                                                  a.id,
                                                  booking.advocateId,
                                                ),
                                          )
                                          .firstOrNull;
                                      final peer = matchedAdv ??
                                          LawyerDirectoryProfile(
                                            id: booking.advocateId,
                                            fullName: booking.advocateName,
                                            title:
                                                booking.advocateTitle.isEmpty
                                                    ? 'Rasmiy Advokat'
                                                    : booking.advocateTitle,
                                            region: 'Toshkent shahri',
                                            specialization: booking
                                                    .advocateSpecialization
                                                    .isEmpty
                                                ? 'Yuridik konsultatsiya'
                                                : booking
                                                      .advocateSpecialization,
                                            experienceYears: 5,
                                            rating: 5.0,
                                            feedbackCount: 1,
                                            wonCasesCount: 10,
                                            consultationPriceUzs: 99000,
                                            contractMonthlyNote:
                                                'YAN360 Advokati',
                                            licenseNumber: 'Tasdiqlangan',
                                            phone: '+998',
                                            assistantName: '-',
                                            assistantRole: '',
                                            assistantPhone: '',
                                            bio: 'YAN360 rasmiy advokati.',
                                            feedbacks:
                                                const <LawyerFeedbackItem>[],
                                          );
                                      _openLawyerChatPage(peer);
                                    },
                                  );
                                }),
                              ],
                            ),
                          ),
                        ),

                      // 4. Pinned Contract Lawyer Banner (if legacy pinnedLawyer exists without active link)
                      if (pinnedLawyer != null && myLinkedAdvocates.isEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          sliver: SliverToBoxAdapter(
                            child: _PinnedAdvocateBannerCard(
                              lawyer: pinnedLawyer,
                              profile: widget.profile,
                              onProfileTap: () =>
                                  _openLawyerProfilePage(pinnedLawyer),
                              onMessageTap: () =>
                                  _openLawyerChatPage(pinnedLawyer),
                            ),
                          ),
                        ),

                      // 5. Sticky Filter Chips + Section Heading (pins right under fixed header)
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _StickyFilterSectionDelegate(
                          height: 102,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                physics: const BouncingScrollPhysics(),
                                child: Row(
                                  children: <Widget>[
                                    FilterChipWidget(
                                      icon: Icons.auto_awesome_rounded,
                                      label: 'Tavsiya etilgan',
                                      selected: _sortMode ==
                                          _LawyerSortMode.recommended,
                                      onTap: () => setState(
                                        () => _sortMode =
                                            _LawyerSortMode.recommended,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilterChipWidget(
                                      icon: Icons.bar_chart_rounded,
                                      label: 'Yuqori reyting',
                                      selected: _sortMode ==
                                          _LawyerSortMode.highestRated,
                                      onTap: () => setState(
                                        () => _sortMode =
                                            _LawyerSortMode.highestRated,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilterChipWidget(
                                      icon: Icons.workspace_premium_outlined,
                                      label: 'Tajribali',
                                      selected: _sortMode ==
                                          _LawyerSortMode.experienced,
                                      onTap: () => setState(
                                        () => _sortMode =
                                            _LawyerSortMode.experienced,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilterChipWidget(
                                      icon: Icons.grid_view_rounded,
                                      label: 'Barchasi',
                                      selected:
                                          _sortMode == _LawyerSortMode.all,
                                      onTap: () => setState(
                                        () => _sortMode = _LawyerSortMode.all,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        _sectionHeading,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _AdvokatPalette.primaryNavy,
                                          fontSize: 17.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.25,
                                        ),
                                      ),
                                    ),
                                    if (_hasAnyFilterOrSearch ||
                                        _sortMode != _LawyerSortMode.all)
                                      InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: _resetAllFilters,
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 2,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Text(
                                                'Barchasini ko‘rish',
                                                style: TextStyle(
                                                  color: _AdvokatPalette
                                                      .primaryBlue,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              SizedBox(width: 3),
                                              Icon(
                                                Icons.arrow_forward_rounded,
                                                size: 15,
                                                color:
                                                    _AdvokatPalette.primaryBlue,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // 7. Loading / Error / Empty / Lawyer Profile Cards List
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomSafePad),
                        sliver: _isLoadingAdvocates
                            ? const SliverToBoxAdapter(
                                child: Column(
                                  children: <Widget>[
                                    _LawyerSkeletonCard(),
                                    SizedBox(height: 12),
                                    _LawyerSkeletonCard(),
                                  ],
                                ),
                              )
                            : _loadError != null && allLawyers.isEmpty
                            ? SliverToBoxAdapter(
                                child: _DirectoryStatusCard(
                                  icon: Icons.wifi_off_rounded,
                                  title: 'Ulanishda xatolik',
                                  subtitle: _loadError!,
                                  actionLabel: 'Qaytadan yuklash',
                                  onAction: _fetchRealAdvocatesFromSupabase,
                                ),
                              )
                            : allLawyers.isEmpty
                            ? SliverToBoxAdapter(
                                child: _DirectoryStatusCard(
                                  icon: _hasAnyFilterOrSearch
                                      ? Icons.search_off_rounded
                                      : Icons.balance_rounded,
                                  title: _hasAnyFilterOrSearch
                                      ? 'Qidiruv bo‘yicha advokat topilmadi'
                                      : 'Hozircha advokatlar topilmadi',
                                  subtitle: _hasAnyFilterOrSearch
                                      ? 'Boshqa so‘z, hudud yoki mutaxassislikni tanlab ko‘ring yoxud filtrlarni tozalang.'
                                      : 'Ro‘yxatni yangilab ko‘ring.',
                                  actionLabel: _hasAnyFilterOrSearch
                                      ? 'Filtrlarni tozalash'
                                      : 'Ro‘yxatni yangilash',
                                  onAction: _hasAnyFilterOrSearch
                                      ? _resetAllFilters
                                      : _fetchRealAdvocatesFromSupabase,
                                ),
                              )
                            : SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final lawyer = allLawyers[index];
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 12),
                                      child: LawyerProfileCard(
                                        lawyer: lawyer,
                                        isPinnedContract:
                                            lawyer.id ==
                                            widget.profile.contractedLawyerId,
                                        unreadCount: YanUnreadChatTracker
                                            .instance
                                            .countForSender(lawyer.id),
                                        onProfileTap: () =>
                                            _openLawyerProfilePage(lawyer),
                                        onMessageTap: () =>
                                            _openLawyerChatPage(lawyer),
                                      ),
                                    );
                                  },
                                  childCount: allLawyers.length,
                                ),
                              ),
                      ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _StickyFilterSectionDelegate extends SliverPersistentHeaderDelegate {
  const _StickyFilterSectionDelegate({
    required this.height,
    required this.child,
  });

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: _AdvokatPalette.mainBackground,
        border: overlapsContent
            ? const Border(
                bottom: BorderSide(color: _AdvokatPalette.divider, width: 1),
              )
            : null,
      ),
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyFilterSectionDelegate oldDelegate) => true;
}

class CustomSearchBar extends StatelessWidget {
  const CustomSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: _AdvokatPalette.mainBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _AdvokatPalette.divider),
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => FocusScope.of(context).unfocus(),
        style: const TextStyle(
          color: _AdvokatPalette.primaryText,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: const TextStyle(
            color: _AdvokatPalette.secondaryText,
            fontSize: 13.8,
            fontWeight: FontWeight.w400,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: _AdvokatPalette.secondaryText,
            size: 20,
          ),
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Tozalash',
                  onPressed: onClear,
                  icon: const Icon(
                    Icons.close_rounded,
                    color: _AdvokatPalette.secondaryText,
                    size: 18,
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
        ),
      ),
    );
  }
}

class _LawyerPageHeader extends StatelessWidget {
  const _LawyerPageHeader({
    required this.title,
    required this.subtitle,
    required this.lawyerCount,
    required this.contextTag,
    required this.isLoading,
    required this.activeFilterCount,
    required this.hasNotifications,
    this.unreadMessageCount = 0,
    required this.searchController,
    required this.onSearchChanged,
    required this.onSearchClear,
    required this.onNotificationTap,
    required this.onRefresh,
    required this.onFilterTap,
  });

  final String title;
  final String subtitle;
  final int lawyerCount;
  final String contextTag;
  final bool isLoading;
  final int activeFilterCount;
  final bool hasNotifications;
  final int unreadMessageCount;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onSearchClear;
  final VoidCallback onNotificationTap;
  final VoidCallback onRefresh;
  final VoidCallback onFilterTap;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;

    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, 16),
          decoration: const BoxDecoration(
            color: _AdvokatPalette.cardBackground,
            border: Border(
              bottom: BorderSide(color: _AdvokatPalette.divider, width: 1),
            ),
          ),
          child: Column(
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.softBlue,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.balance_rounded,
                      color: _AdvokatPalette.primaryBlue,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _AdvokatPalette.primaryText,
                            fontSize: 20.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _AdvokatPalette.secondaryText,
                            fontSize: 12.8,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Notification button (44x44 accessible touch target)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onNotificationTap,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: _AdvokatPalette.softBlue,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _AdvokatPalette.divider,
                                ),
                              ),
                              child: const Icon(
                                Icons.notifications_none_rounded,
                                color: _AdvokatPalette.primaryBlue,
                                size: 20,
                              ),
                            ),
                            if (unreadMessageCount > 0)
                              Positioned(
                                right: -2,
                                top: -2,
                                child: UnreadCountBadge(
                                  count: unreadMessageCount,
                                  compact: true,
                                  borderColor: _AdvokatPalette.cardBackground,
                                ),
                              )
                            else if (hasNotifications)
                              Positioned(
                                right: 5,
                                top: 5,
                                child: Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color: _AdvokatPalette.successGreen,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _AdvokatPalette.cardBackground,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // Filter/settings button (44x44 accessible touch target)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onFilterTap,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: activeFilterCount > 0
                                    ? _AdvokatPalette.primaryBlue
                                    : _AdvokatPalette.softBlue,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: activeFilterCount > 0
                                      ? _AdvokatPalette.primaryBlue
                                      : _AdvokatPalette.divider,
                                ),
                              ),
                              child: Icon(
                                CupertinoIcons.slider_horizontal_3,
                                color: activeFilterCount > 0
                                    ? Colors.white
                                    : _AdvokatPalette.primaryBlue,
                                size: 19,
                              ),
                            ),
                            if (activeFilterCount > 0)
                              Positioned(
                                right: 1,
                                top: 1,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: _AdvokatPalette.successGreen,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _AdvokatPalette.primaryNavy,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      '$activeFilterCount',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              CustomSearchBar(
                controller: searchController,
                hintText: 'Advokat yoki mutaxassislikni qidiring...',
                onChanged: onSearchChanged,
                onClear: onSearchClear,
              ),
            ],
          ),
        ),
        // Compact Summary Info Strip
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: _AdvokatPalette.cardBackground,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: _AdvokatPalette.divider),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.groups_rounded,
                  size: 16,
                  color: _AdvokatPalette.primaryBlue,
                ),
                const SizedBox(width: 7),
                Text(
                  '$lawyerCount ta advokat topildi',
                  style: const TextStyle(
                    color: _AdvokatPalette.primaryText,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Container(
                  height: 13,
                  width: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: _AdvokatPalette.divider,
                ),
                const Icon(
                  Icons.verified_rounded,
                  size: 14,
                  color: _AdvokatPalette.secondaryText,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    contextTag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _AdvokatPalette.secondaryText,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: isLoading ? null : onRefresh,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: isLoading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _AdvokatPalette.primaryBlue,
                            ),
                          )
                        : const Icon(
                            Icons.refresh_rounded,
                            size: 16,
                            color: _AdvokatPalette.primaryBlue,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Independently copyable identifier widget (min 44x44 touch target).
/// Always copies the complete untruncated [fullId] to clipboard.
class CopyableIdWidget extends StatefulWidget {
  const CopyableIdWidget({
    super.key,
    required this.label,
    required this.fullId,
    required this.displayId,
    required this.copiedMessage,
    required this.icon,
  });

  final String label;
  final String fullId;
  final String displayId;
  final String copiedMessage;
  final IconData icon;

  @override
  State<CopyableIdWidget> createState() => _CopyableIdWidgetState();
}

class _CopyableIdWidgetState extends State<CopyableIdWidget> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyFullId() async {
    final valueToCopy = widget.fullId.trim();
    if (valueToCopy.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: valueToCopy));
    HapticFeedback.lightImpact();

    _resetTimer?.cancel();
    if (mounted) {
      setState(() => _copied = true);
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _AdvokatPalette.primaryNavy,
          duration: const Duration(seconds: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          content: Row(
            children: <Widget>[
              const Icon(
                Icons.check_circle_rounded,
                color: _AdvokatPalette.successGreen,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.copiedMessage,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    _resetTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _copyFullId,
        borderRadius: BorderRadius.circular(11),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _copied
                  ? const Color(0xFFECFDF5)
                  : _AdvokatPalette.mainBackground,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: _copied
                    ? _AdvokatPalette.successGreen.withValues(alpha: 0.5)
                    : _AdvokatPalette.divider,
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  widget.icon,
                  size: 16,
                  color: _copied
                      ? _AdvokatPalette.successGreen
                      : _AdvokatPalette.primaryNavy,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _AdvokatPalette.secondaryText,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.displayId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _AdvokatPalette.primaryText,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    key: ValueKey<bool>(_copied),
                    size: 15,
                    color: _copied
                        ? _AdvokatPalette.successGreen
                        : _AdvokatPalette.primaryBlue,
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

/// Premium Personal Lawyer Card with active contract status,
/// independently copyable Advokat ID & Mijoz ID, case count, and core actions.
class PersonalLawyerCard extends StatelessWidget {
  const PersonalLawyerCard({
    super.key,
    required this.link,
    required this.lawyer,
    required this.onProfileTap,
    required this.onOpenChat,
    required this.onStartCall,
    required this.onOpenCaseFolder,
    required this.onOpenProgress,
    this.unreadCount = 0,
  });

  final AdvocateClientLink link;
  final LawyerDirectoryProfile lawyer;
  final VoidCallback onProfileTap;
  final VoidCallback onOpenChat;
  final void Function(bool isVideo) onStartCall;
  final VoidCallback onOpenCaseFolder;
  final VoidCallback onOpenProgress;
  final int unreadCount;

  void _showCallOptions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _AdvokatPalette.divider,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  lawyer.fullName,
                  style: const TextStyle(
                    color: _AdvokatPalette.primaryNavy,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            onStartCall(false);
                          },
                          icon: const Icon(Icons.call_rounded, size: 18),
                          label: const Text(
                            'Ovozli aloqa',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _AdvokatPalette.primaryBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            onStartCall(true);
                          },
                          icon: const Icon(Icons.videocam_rounded, size: 18),
                          label: const Text(
                            'Video aloqa',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _AdvokatPalette.successGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showWorkHistoryOptions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.divider,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Ishlar tarixi va hujjatlar',
                  style: TextStyle(
                    color: _AdvokatPalette.primaryNavy,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: _AdvokatPalette.divider),
                  ),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.primaryNavy,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      CupertinoIcons.folder_fill,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                  title: const Text(
                    'Ish jildi (9 modul)',
                    style: TextStyle(
                      color: _AdvokatPalette.primaryText,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: const Text(
                    'Hujjatlar, sud jadvali, to‘lovlar va topshiriqlar',
                    style: TextStyle(
                      color: _AdvokatPalette.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: _AdvokatPalette.secondaryText,
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenCaseFolder();
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: _AdvokatPalette.divider),
                  ),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF3FC),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.timeline_rounded,
                      color: _AdvokatPalette.primaryBlue,
                      size: 20,
                    ),
                  ),
                  title: const Text(
                    'Ish jarayoni bosqichlari',
                    style: TextStyle(
                      color: _AdvokatPalette.primaryText,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: const Text(
                    'Ishning joriy holati va bajarilgan qadamlar',
                    style: TextStyle(
                      color: _AdvokatPalette.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: _AdvokatPalette.secondaryText,
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenProgress();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final advocateDisplayId =
        ContractLinkRepository.instance.shortDisplayId(link.advocateId);
    final clientDisplayId =
        ContractLinkRepository.instance.shortDisplayId(link.clientId);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _AdvokatPalette.successGreen.withValues(alpha: 0.42),
          width: 1.25,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0D15345B),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.verified_user_rounded,
                size: 16,
                color: _AdvokatPalette.successGreen,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'SHAXSIY ADVOKATINGIZ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _AdvokatPalette.successGreen,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: _AdvokatPalette.successGreen,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Faol',
                      style: TextStyle(
                        color: _AdvokatPalette.successGreen,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          InkWell(
            onTap: onProfileTap,
            borderRadius: BorderRadius.circular(14),
            child: Row(
              children: <Widget>[
                _LawyerAvatarPortrait(
                  initials: lawyer.initials,
                  avatarBase64: lawyer.avatarBase64,
                  avatarUrl: lawyer.avatarUrl,
                  isOnline: lawyer.isOnline,
                  size: 56,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              lawyer.fullName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _AdvokatPalette.primaryNavy,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          if (lawyer.isVerifiedPartner) ...<Widget>[
                            const SizedBox(width: 5),
                            const Icon(
                              Icons.verified_rounded,
                              size: 17,
                              color: _AdvokatPalette.primaryBlue,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Rasmiy shartnoma asosida • ${lawyer.wonCasesCount > 0 ? "${lawyer.wonCasesCount} ta ish" : "9 ta modul"}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _AdvokatPalette.secondaryText,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: _AdvokatPalette.secondaryText,
                  size: 22,
                ),
              ],
            ),
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: _AdvokatPalette.divider),
          ),

          // Independently Copyable Advokat ID & Mijoz ID
          Row(
            children: <Widget>[
              Expanded(
                child: CopyableIdWidget(
                  label: 'Advokat ID',
                  fullId: link.advocateId,
                  displayId: advocateDisplayId,
                  copiedMessage: 'Advokat ID nusxalandi',
                  icon: Icons.description_outlined,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CopyableIdWidget(
                  label: 'Mijoz ID',
                  fullId: link.clientId,
                  displayId: clientDisplayId,
                  copiedMessage: 'Mijoz ID nusxalandi',
                  icon: Icons.badge_outlined,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: <Widget>[
              Expanded(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    SizedBox(
                      height: 44,
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: onOpenChat,
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 16,
                        ),
                        label: const Text(
                          'Chat',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _AdvokatPalette.primaryBlue,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    if (unreadCount > 0)
                      Positioned(
                        top: -7,
                        right: -5,
                        child: IgnorePointer(
                          child: UnreadCountBadge(
                            count: unreadCount,
                            borderColor: _AdvokatPalette.cardBackground,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: () => _showCallOptions(context),
                    icon: const Icon(
                      Icons.call_outlined,
                      size: 16,
                      color: _AdvokatPalette.primaryNavy,
                    ),
                    label: const Text(
                      'Qo‘ng‘iroq',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _AdvokatPalette.primaryNavy,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: _AdvokatPalette.divider),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: () => _showWorkHistoryOptions(context),
                    icon: const Icon(
                      Icons.folder_outlined,
                      size: 16,
                      color: _AdvokatPalette.primaryNavy,
                    ),
                    label: const Text(
                      'Ishlar tarixi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _AdvokatPalette.primaryNavy,
                        fontSize: 12.8,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: _AdvokatPalette.divider),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class FilterChipWidget extends StatelessWidget {
  const FilterChipWidget({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? _AdvokatPalette.primaryBlue
                : _AdvokatPalette.cardBackground,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? _AdvokatPalette.primaryBlue
                  : _AdvokatPalette.divider,
            ),
            boxShadow: selected
                ? const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x261976D2),
                      blurRadius: 10,
                      offset: Offset(0, 4),
                    ),
                  ]
                : const <BoxShadow>[],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 15,
                  color: selected
                      ? Colors.white
                      : _AdvokatPalette.primaryNavy,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                softWrap: false,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? Colors.white
                      : _AdvokatPalette.primaryText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _SortTabPill = FilterChipWidget;

class _DirectoryStatusCard extends StatelessWidget {
  const _DirectoryStatusCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _AdvokatPalette.divider),
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              color: Color(0xFFEAF3FC),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: _AdvokatPalette.primaryBlue,
              size: 25,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _AdvokatPalette.primaryNavy,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _AdvokatPalette.secondaryText,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 44,
            child: ElevatedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _AdvokatPalette.primaryBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LawyerSkeletonCard extends StatelessWidget {
  const _LawyerSkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdvokatPalette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 58,
                height: 58,
                decoration: const BoxDecoration(
                  color: Color(0xFFEAF0F7),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      height: 14,
                      width: 140,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF0F7),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 11,
                      width: 105,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5FA),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            height: 11,
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5FA),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5FA),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF0F7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterSectionHeader extends StatelessWidget {
  const _FilterSectionHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badgeText,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String badgeText;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: 34,
          height: 34,
          decoration: const BoxDecoration(
            color: Color(0xFFEAF3FC),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 17, color: const Color(0xFF1677D2)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  color: Color(0xFF102B50),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 11.8,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _SelectedCountBadge(label: badgeText),
      ],
    );
  }
}

class _SelectedCountBadge extends StatelessWidget {
  const _SelectedCountBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF3FC),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xFF1677D2),
          fontSize: 11.2,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _FilterSearchField extends StatelessWidget {
  const _FilterSearchField({
    required this.controller,
    required this.hintText,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        cursorColor: const Color(0xFF1677D2),
        style: const TextStyle(
          color: Color(0xFF102B50),
          fontSize: 13.8,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: const Color(0xFFF3F6FA),
          hintText: hintText,
          hintStyle: const TextStyle(
            color: Color(0xFF8A9AB0),
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 19,
            color: Color(0xFF64748B),
          ),
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  onPressed: onClear,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: Color(0xFF64748B),
                  ),
                )
              : null,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFDCE6F2), width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF1677D2), width: 1.4),
          ),
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FilterChipPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9.5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF1677D2) : Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: active ? const Color(0xFF1677D2) : const Color(0xFFDCE6F2),
            width: 1,
          ),
          boxShadow: active
              ? <BoxShadow>[
                  BoxShadow(
                    color: const Color(0xFF1677D2).withValues(alpha: 0.20),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : const <BoxShadow>[],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.8,
                  fontWeight: FontWeight.w600,
                  color: active ? Colors.white : const Color(0xFF102B50),
                ),
              ),
            ),
            if (active) ...<Widget>[
              const SizedBox(width: 6),
              const Icon(
                Icons.check_rounded,
                size: 15,
                color: Colors.white,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FilterBottomAction extends StatelessWidget {
  const _FilterBottomAction({
    required this.resultCount,
    required this.onPressed,
  });

  final int resultCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1677D2),
          foregroundColor: Colors.white,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
        child: Row(
          children: <Widget>[
            const SizedBox(width: 20),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(
                    Icons.groups_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      'Natijalarni ko‘rsatish ($resultCount advokat)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.8,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_rounded,
              size: 20,
              color: Colors.white,
            ),
          ],
        ),
      ),
    );
  }
}

class _PinnedAdvocateBannerCard extends StatelessWidget {
  final LawyerDirectoryProfile lawyer;
  final UserProfileData profile;
  final VoidCallback onProfileTap;
  final VoidCallback onMessageTap;

  const _PinnedAdvocateBannerCard({
    required this.lawyer,
    required this.profile,
    required this.onProfileTap,
    required this.onMessageTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: YanColors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: YanColors.primaryBlue.withValues(alpha: 0.45),
          width: 1.4,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x161677D2),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: YanColors.primaryBlue,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.push_pin_rounded, size: 12, color: Colors.white),
                    SizedBox(width: 5),
                    Text(
                      'BIRIKTIRILGAN ADVOKAT • PINNED',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.star_rounded,
                    size: 16,
                    color: Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    lawyer.rating.toStringAsFixed(2),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                  Text(
                    ' (${lawyer.feedbackCount} izoh)',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: YanColors.mutedText,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _LawyerAvatarPortrait(
                initials: lawyer.initials,
                avatarBase64: lawyer.avatarBase64,
                avatarUrl: lawyer.avatarUrl,
                isOnline: lawyer.isOnline,
                size: 58,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            lawyer.fullName,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: YanColors.primaryNavy,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.verified_rounded,
                          size: 17,
                          color: YanColors.primaryBlue,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      lawyer.specialization.trim().isNotEmpty
                          ? '${lawyer.title} • ${lawyer.specialization.trim()}'
                          : lawyer.title,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: YanColors.primaryBlue,
                      ),
                    ),
                    if (lawyer.licenseNumber.trim().isNotEmpty ||
                        lawyer.region.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        <String>[
                          if (lawyer.licenseNumber.trim().isNotEmpty)
                            'Litsenziya: ${lawyer.licenseNumber.trim()}',
                          if (lawyer.region.trim().isNotEmpty)
                            lawyer.region.trim(),
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: YanColors.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (lawyer.bio.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              lawyer.bio.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: YanColors.primaryNavy,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _CardPillButton(
                  label: 'Profil',
                  isPrimary: false,
                  onTap: onProfileTap,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _CardPillButton(
                  label: 'Xabar',
                  isPrimary: true,
                  onTap: onMessageTap,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class LawyerProfileCard extends StatefulWidget {
  const LawyerProfileCard({
    super.key,
    required this.lawyer,
    required this.isPinnedContract,
    required this.onProfileTap,
    required this.onMessageTap,
    this.unreadCount = 0,
  });

  final LawyerDirectoryProfile lawyer;
  final bool isPinnedContract;
  final VoidCallback onProfileTap;
  final VoidCallback onMessageTap;
  final int unreadCount;

  @override
  State<LawyerProfileCard> createState() => _LawyerProfileCardState();
}

class _LawyerProfileCardState extends State<LawyerProfileCard> {
  bool _bioExpanded = false;

  @override
  Widget build(BuildContext context) {
    final lawyer = widget.lawyer;
    final cleanSpec = lawyer.specialization.trim();
    final cleanRegion = lawyer.region.trim();
    final cleanLicense = lawyer.licenseNumber.trim();
    final cleanBio = lawyer.bio.trim();
    final showExpandBio = cleanBio.length > 105;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: widget.isPinnedContract
              ? _AdvokatPalette.primaryBlue.withValues(alpha: 0.45)
              : _AdvokatPalette.divider,
          width: widget.isPinnedContract ? 1.3 : 1.0,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0A15345B),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _LawyerAvatarPortrait(
                initials: lawyer.initials,
                avatarBase64: lawyer.avatarBase64,
                avatarUrl: lawyer.avatarUrl,
                isOnline: lawyer.isOnline,
                size: 58,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            lawyer.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: _AdvokatPalette.primaryText,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        if (lawyer.isVerifiedPartner) ...<Widget>[
                          const SizedBox(width: 5),
                          const Icon(
                            Icons.verified_rounded,
                            size: 17,
                            color: _AdvokatPalette.primaryBlue,
                          ),
                        ],
                      ],
                    ),
                    if (cleanSpec.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          const Icon(
                            Icons.folder_outlined,
                            size: 14,
                            color: _AdvokatPalette.primaryBlue,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              cleanSpec,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _AdvokatPalette.primaryText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (cleanRegion.isNotEmpty ||
                        lawyer.experienceYears > 0) ...<Widget>[
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          const Icon(
                            Icons.location_on_outlined,
                            size: 13.5,
                            color: _AdvokatPalette.secondaryText,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              <String>[
                                if (cleanRegion.isNotEmpty) cleanRegion,
                                if (lawyer.experienceYears > 0)
                                  '${lawyer.experienceYears} yil tajriba',
                              ].join('  •  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.2,
                                fontWeight: FontWeight.w500,
                                color: _AdvokatPalette.secondaryText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              RatingWidget(
                rating: lawyer.rating,
                feedbackCount: lawyer.feedbackCount,
              ),
            ],
          ),
          if (cleanBio.isNotEmpty) ...<Widget>[
            const SizedBox(height: 11),
            Text(
              cleanBio,
              maxLines: _bioExpanded ? null : 3,
              overflow: _bioExpanded
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w400,
                color: _AdvokatPalette.primaryText.withValues(alpha: 0.86),
                height: 1.45,
              ),
            ),
            if (showExpandBio)
              GestureDetector(
                onTap: () => setState(() => _bioExpanded = !_bioExpanded),
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        _bioExpanded ? 'Yashirish' : 'Batafsil',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _AdvokatPalette.primaryBlue,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _bioExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: _AdvokatPalette.primaryBlue,
                      ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 11),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              _LawyerMetaTag(
                dotColor: lawyer.isOnline
                    ? _AdvokatPalette.successGreen
                    : _AdvokatPalette.secondaryText,
                label: lawyer.isOnline ? 'Onlayn' : 'Oflayn',
                bgColor: lawyer.isOnline
                    ? const Color(0xFFECFDF5)
                    : _AdvokatPalette.mainBackground,
                fgColor: lawyer.isOnline
                    ? _AdvokatPalette.successGreen
                    : _AdvokatPalette.secondaryText,
              ),
              if (cleanLicense.isNotEmpty)
                _LawyerMetaTag(
                  icon: Icons.badge_outlined,
                  label: cleanLicense,
                  bgColor: _AdvokatPalette.mainBackground,
                  fgColor: _AdvokatPalette.primaryText,
                  iconColor: _AdvokatPalette.secondaryText,
                ),
            ],
          ),
          const SizedBox(height: 14),
          _LawyerActionButtons(
            onProfileTap: widget.onProfileTap,
            onMessageTap: widget.onMessageTap,
            unreadCount: widget.unreadCount,
          ),
        ],
      ),
    );
  }
}

class RatingWidget extends StatelessWidget {
  const RatingWidget({
    super.key,
    required this.rating,
    required this.feedbackCount,
  });

  final double rating;
  final int feedbackCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _AdvokatPalette.divider),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.star_rounded,
                size: 15,
                color: Color(0xFFF59E0B),
              ),
              const SizedBox(width: 3),
              Text(
                feedbackCount > 0 ? rating.toStringAsFixed(2) : 'Yangi',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: _AdvokatPalette.primaryNavy,
                ),
              ),
            ],
          ),
          if (feedbackCount > 0) ...<Widget>[
            const SizedBox(height: 1),
            Text(
              '($feedbackCount ta baho)',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: _AdvokatPalette.secondaryText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LawyerMetaTag extends StatelessWidget {
  const _LawyerMetaTag({
    required this.label,
    required this.bgColor,
    required this.fgColor,
    this.icon,
    this.iconColor,
    this.dotColor,
  });

  final String label;
  final Color bgColor;
  final Color fgColor;
  final IconData? icon;
  final Color? iconColor;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (dotColor != null) ...<Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...<Widget>[
            Icon(icon, size: 13, color: iconColor ?? fgColor),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w600,
                color: fgColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LawyerActionButtons extends StatelessWidget {
  const _LawyerActionButtons({
    required this.onProfileTap,
    required this.onMessageTap,
    this.unreadCount = 0,
  });

  final VoidCallback onProfileTap;
  final VoidCallback onMessageTap;
  final int unreadCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: onProfileTap,
              icon: const Icon(
                Icons.person_outline_rounded,
                size: 18,
                color: _AdvokatPalette.primaryBlue,
              ),
              label: const Text(
                'Profil',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _AdvokatPalette.primaryBlue,
                ),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                side: const BorderSide(
                  color: _AdvokatPalette.primaryBlue,
                  width: 1.2,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              SizedBox(
                height: 44,
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: onMessageTap,
                  icon: const Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 17,
                    color: Colors.white,
                  ),
                  label: const Text(
                    'Xabar',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _AdvokatPalette.primaryBlue,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              if (unreadCount > 0)
                Positioned(
                  top: -7,
                  right: -5,
                  child: IgnorePointer(
                    child: UnreadCountBadge(
                      count: unreadCount,
                      borderColor: _AdvokatPalette.cardBackground,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpecialtyTagPill extends StatelessWidget {
  final String label;
  final bool isHighlight;

  const _SpecialtyTagPill({
    required this.label,
    this.isHighlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isHighlight
            ? YanColors.successGreen.withValues(alpha: 0.12)
            : YanColors.lightBlue,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: isHighlight ? const Color(0xFF0A936B) : YanColors.primaryNavy,
        ),
      ),
    );
  }
}

class _CardPillButton extends StatelessWidget {
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _CardPillButton({
    required this.label,
    required this.isPrimary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: isPrimary ? YanColors.primaryBlue : YanColors.lightBlue,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isPrimary
                ? YanColors.primaryBlue
                : YanColors.primaryBlue.withValues(alpha: 0.35),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: isPrimary ? Colors.white : YanColors.primaryBlue,
          ),
        ),
      ),
    );
  }
}

class _LawyerAvatarPortrait extends StatelessWidget {
  final String initials;
  final bool isOnline;
  final double size;
  final String? avatarBase64;
  final String? avatarUrl;

  const _LawyerAvatarPortrait({
    required this.initials,
    required this.isOnline,
    this.size = 54,
    this.avatarBase64,
    this.avatarUrl,
  });

  static final Map<String, Uint8List> _decodedCache = <String, Uint8List>{};

  static Uint8List? _decodeAvatarBytes(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final cached = _decodedCache[trimmed];
    if (cached != null) return cached;
    try {
      final bytes = base64Decode(trimmed);
      if (bytes.isEmpty) return null;
      if (_decodedCache.length > 60) {
        _decodedCache.clear();
      }
      _decodedCache[trimmed] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Widget _buildInitials() {
    return Center(
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.34,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _decodeAvatarBytes(avatarBase64);
    final cleanUrl = (avatarUrl ?? '').trim();

    Widget inner;
    if (bytes != null) {
      inner = Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => _buildInitials(),
      );
    } else if (cleanUrl.isNotEmpty) {
      inner = Image.network(
        cleanUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => _buildInitials(),
      );
    } else {
      inner = _buildInitials();
    }

    return Stack(
      children: <Widget>[
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: YanColors.primaryNavy,
            border: Border.all(
              color: YanColors.primaryBlue.withValues(alpha: 0.35),
              width: 2,
            ),
          ),
          child: ClipOval(child: inner),
        ),
        Positioned(
          right: 1,
          bottom: 1,
          child: Container(
            width: 13,
            height: 13,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isOnline ? const Color(0xFF16A36A) : const Color(0xFF94A3B8),
              border: Border.all(color: Colors.white, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// LAWYER DETAIL PROFILE PAGE (DEDICATED SUPABASE PROFILE & CONTRACT SIGNING)
// ============================================================================
class LawyerDetailProfilePage extends StatefulWidget {
  final LawyerDirectoryProfile lawyer;
  final UserProfileData profile;

  const LawyerDetailProfilePage({
    super.key,
    required this.lawyer,
    required this.profile,
  });

  @override
  State<LawyerDetailProfilePage> createState() =>
      _LawyerDetailProfilePageState();
}

class _LawyerDetailProfilePageState extends State<LawyerDetailProfilePage> {
  int _selectedDetailTab = 0;
  bool _isSigningContract = false;

  void _openChat(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: widget.lawyer,
          profile: widget.profile,
        ),
      ),
    );
  }

  Future<void> _bookOrSignContract(BuildContext context) async {
    if (_isSigningContract) return;
    final currentUser = Supabase.instance.client.auth.currentUser;
    final myId = (currentUser?.id != null && currentUser!.id.isNotEmpty)
        ? currentUser.id
        : userProfile.value.clientId;

    if (ContractLinkRepository.instance.isLinked(myId, widget.lawyer.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Siz allaqachon ${widget.lawyer.fullName} bilan rasmiy shartnoma orqali bog‘langansiz.',
          ),
          backgroundColor: YanColors.successGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
      _openChat(context);
      return;
    }

    final caseController = TextEditingController();
    final submittedCase = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCEBFF),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.handshake_rounded,
                          color: Color(0xFF059669),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Shartnoma taklifi yuborish',
                              style: TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0B1F3A),
                              ),
                            ),
                            Text(
                              'Advokat: ${widget.lawyer.fullName}',
                              style: const TextStyle(
                                fontSize: 12.2,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1677FF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Nega bu advokatga tayanmoqchisiz? Aynan qaysi masalada murojaat qilayotganingizni bayon eta olasizmi?',
                    style: TextStyle(
                      fontSize: 13.2,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0B1F3A),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: caseController,
                    maxLines: 4,
                    style: const TextStyle(
                      fontSize: 13.8,
                      color: Color(0xFF0B1F3A),
                    ),
                    decoration: InputDecoration(
                      hintText:
                          'Masalan: Oila/mulk masalasida huquqiy himoya kerak, sudda ishtirok etish va hujjatlarni tayyorlash bo‘yicha...',
                      hintStyle: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF94A3B8),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF0F7FF),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(color: Color(0xFFDCEBFF)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: Color(0xFF10B981),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        final txt = caseController.text.trim();
                        if (txt.length < 6) {
                          ScaffoldMessenger.of(sheetCtx).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Iltimos, masalangiz haqida qisqacha ma’lumot kiriting.',
                              ),
                              backgroundColor: Color(0xFFE11D48),
                            ),
                          );
                          return;
                        }
                        Navigator.pop(sheetCtx, txt);
                      },
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text(
                        'Shartnoma taklifini yuborish',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
          ),
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 400), caseController.dispose);

    if (submittedCase == null || submittedCase.isEmpty || !mounted) return;
    setState(() => _isSigningContract = true);

    try {
      final inv = await ContractLinkRepository.instance.createInvitation(
        senderId: myId,
        senderRole: 'client',
        senderName: userProfile.value.displayName,
        clientId: myId,
        clientName: userProfile.value.displayName,
        advocateId: widget.lawyer.id,
        advocateName: widget.lawyer.fullName,
        caseSummary: submittedCase,
      );
      if (inv != null && mounted) {
        await AdvocateClientChatPage.sendContractInvitationAndOpenChat(
          context: context,
          peer: widget.lawyer,
          myProfile: userProfile.value,
          invitation: inv,
        );
      }
    } finally {
      if (mounted) setState(() => _isSigningContract = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lawyer = widget.lawyer;

    return Scaffold(
      backgroundColor: YanColors.background,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: <Widget>[
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: YanColors.white,
                        border: Border.all(color: YanColors.border),
                      ),
                      child: const Icon(
                        Icons.arrow_back_rounded,
                        size: 20,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ),
                  const Expanded(
                    child: Text(
                      'Advokat Profili',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ),
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: YanColors.white,
                      border: Border.all(color: YanColors.border),
                    ),
                    child: const Icon(
                      Icons.verified_user_rounded,
                      size: 19,
                      color: YanColors.primaryBlue,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                child: Column(
                  children: <Widget>[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: YanColors.white,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: YanColors.border),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Color(0x0D0E2A54),
                            blurRadius: 22,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        children: <Widget>[
                          _LawyerAvatarPortrait(
                            initials: lawyer.initials,
                avatarBase64: lawyer.avatarBase64,
                avatarUrl: lawyer.avatarUrl,
                            isOnline: lawyer.isOnline,
                            size: 86,
                          ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  lawyer.fullName,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w900,
                                    color: YanColors.primaryNavy,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.verified_rounded,
                                color: YanColors.primaryBlue,
                                size: 20,
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            lawyer.specialization.trim().isNotEmpty
                                ? 'Litsenziyali advokat • ${lawyer.specialization.trim()}'
                                : lawyer.title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: YanColors.primaryBlue,
                            ),
                          ),
                          if (lawyer.licenseNumber.trim().isNotEmpty ||
                              lawyer.region.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(
                              <String>[
                                if (lawyer.licenseNumber.trim().isNotEmpty)
                                  'Litsenziya: ${lawyer.licenseNumber.trim()}',
                                if (lawyer.region.trim().isNotEmpty)
                                  lawyer.region.trim(),
                              ].join(' • '),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: YanColors.mutedText,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),

                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: <Widget>[
                              _CircleProfileActionButton(
                                icon: Icons.chat_bubble_rounded,
                                label: 'Xabar',
                                isPrimary: true,
                                onTap: () => _openChat(context),
                              ),
                              GestureDetector(
                                onTap: () => _bookOrSignContract(context),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Container(
                                      width: 54,
                                      height: 54,
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: <Color>[
                                            Color(0xFF10B981),
                                            Color(0xFF059669),
                                          ],
                                        ),
                                        shape: BoxShape.circle,
                                        boxShadow: <BoxShadow>[
                                          BoxShadow(
                                            color: const Color(0xFF10B981)
                                                .withValues(alpha: 0.35),
                                            blurRadius: 14,
                                            offset: const Offset(0, 5),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.handshake_rounded,
                                        color: Colors.white,
                                        size: 24,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    const Text(
                                      'Shartnoma',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF059669),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 18),
                          const Divider(height: 1, color: Color(0xFFE7EFFA)),
                          const SizedBox(height: 14),

                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _LawyerDetailStatCol(
                                  value: lawyer.feedbackCount > 0
                                      ? lawyer.rating.toStringAsFixed(1)
                                      : 'Yangi',
                                  label: lawyer.feedbackCount > 0
                                      ? 'Reyting (${lawyer.feedbackCount})'
                                      : 'Reyting',
                                  icon: Icons.star_rounded,
                                  iconColor: const Color(0xFFF59E0B),
                                ),
                              ),
                              Container(
                                width: 1,
                                height: 34,
                                color: const Color(0xFFE7EFFA),
                              ),
                              Expanded(
                                child: _LawyerDetailStatCol(
                                  value: lawyer.isVerifiedPartner
                                      ? 'Tasdiqlangan'
                                      : 'Tekshiruvda',
                                  label: 'Litsenziya holati',
                                  icon: Icons.verified_user_rounded,
                                  iconColor: YanColors.successGreen,
                                ),
                              ),
                              if (lawyer.experienceYears > 0) ...<Widget>[
                                Container(
                                  width: 1,
                                  height: 34,
                                  color: const Color(0xFFE7EFFA),
                                ),
                                Expanded(
                                  child: _LawyerDetailStatCol(
                                    value: '${lawyer.experienceYears} yil',
                                    label: 'Ish tajribasi',
                                    icon: Icons.business_rounded,
                                    iconColor: YanColors.primaryBlue,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: YanColors.lightBlue,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _MonochromaticSegmentButton(
                              label: 'Haqida',
                              selected: _selectedDetailTab == 0,
                              onTap: () =>
                                  setState(() => _selectedDetailTab = 0),
                            ),
                          ),
                          Expanded(
                            child: _MonochromaticSegmentButton(
                              label: 'Tasdiqlangan hujjatlar',
                              selected: _selectedDetailTab == 1,
                              onTap: () =>
                                  setState(() => _selectedDetailTab = 1),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    if (_selectedDetailTab == 0)
                      Builder(
                        builder: (_) {
                          final cleanBio = lawyer.bio.trim();
                          final cleanPhone =
                              lawyer.phone.trim().isNotEmpty &&
                                      lawyer.phone.trim() != '+998'
                                  ? lawyer.phone.trim()
                                  : '';
                          final cleanLicense = lawyer.licenseNumber.trim();
                          final cleanSpec = lawyer.specialization.trim();
                          final cleanRegion = lawyer.region.trim();
                          final hasAnyDetails = cleanBio.isNotEmpty ||
                              cleanPhone.isNotEmpty ||
                              cleanLicense.isNotEmpty ||
                              cleanSpec.isNotEmpty ||
                              cleanRegion.isNotEmpty ||
                              lawyer.experienceYears > 0;

                          return Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              color: YanColors.white,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: YanColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Advokat haqida ma’lumot',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: YanColors.primaryNavy,
                                  ),
                                ),
                                if (!hasAnyDetails) ...<Widget>[
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Advokat hali qo‘shimcha ma’lumotlarni kiritmagan.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: YanColors.mutedText,
                                      fontStyle: FontStyle.italic,
                                      height: 1.45,
                                    ),
                                  ),
                                ] else ...<Widget>[
                                  if (cleanBio.isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 8),
                                    Text(
                                      cleanBio,
                                      style: const TextStyle(
                                        fontSize: 13.2,
                                        color: YanColors.mutedText,
                                        height: 1.5,
                                      ),
                                    ),
                                  ],
                                  if (cleanPhone.isNotEmpty ||
                                      cleanLicense.isNotEmpty ||
                                      cleanSpec.isNotEmpty ||
                                      cleanRegion.isNotEmpty ||
                                      lawyer.experienceYears > 0) ...<Widget>[
                                    SizedBox(
                                      height: cleanBio.isNotEmpty ? 14 : 10,
                                    ),
                                    if (cleanPhone.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Telefon raqami',
                                        value: cleanPhone,
                                      ),
                                    if (cleanLicense.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Litsenziya raqami',
                                        value: cleanLicense,
                                      ),
                                    if (cleanSpec.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Mutaxassisligi',
                                        value: cleanSpec,
                                      ),
                                    if (cleanRegion.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Hudud',
                                        value: cleanRegion,
                                      ),
                                    if (lawyer.experienceYears > 0)
                                      _DetailInfoRow(
                                        label: 'Ish tajribasi',
                                        value: '${lawyer.experienceYears} yil',
                                      ),
                                  ],
                                ],
                              ],
                            ),
                          );
                        },
                      )
                    else
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: YanColors.white,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: YanColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Tasdiqlangan hujjatlar',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: YanColors.primaryNavy,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _VerifiedDocRow(
                              title: '1. Advokatlik litsenziyasi',
                              subtitle: lawyer.licenseNumber.trim().isNotEmpty
                                  ? 'Raqami: ${lawyer.licenseNumber.trim()}'
                                  : 'Rasmiy ro‘yxatdan o‘tgan',
                            ),
                            const SizedBox(height: 8),
                            const _VerifiedDocRow(
                              title: '2. Advokatlik guvohnomasi (Old va Orqa)',
                              subtitle: 'Rasmiy tasdiqlangan',
                            ),
                            const SizedBox(height: 8),
                            const _VerifiedDocRow(
                              title: '3. Faoliyat ko‘rsatadigan tuzilma STIR',
                              subtitle: 'Rasmiy ro‘yxatdan o‘tkazilgan',
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),

            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: const BoxDecoration(
                color: YanColors.white,
                border: Border(top: BorderSide(color: Color(0xFFE5EFFA))),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _bookOrSignContract(context),
                      icon: const Icon(Icons.handshake_rounded, size: 18),
                      label: const Text(
                        'Shartnoma tuzish',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        elevation: 2,
                        shadowColor: const Color(0xFF10B981).withValues(alpha: 0.4),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SolidPrimaryButton(
                      label: 'Xabar yozish',
                      icon: Icons.chat_bubble_rounded,
                      onPressed: () => _openChat(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailInfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailInfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: YanColors.mutedText,
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: YanColors.primaryNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VerifiedDocRow extends StatelessWidget {
  final String title;
  final String subtitle;

  const _VerifiedDocRow({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: YanColors.lightBlue,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.verified_rounded,
            color: YanColors.successGreen,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: YanColors.primaryNavy,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: YanColors.mutedText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleProfileActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _CircleProfileActionButton({
    required this.icon,
    required this.label,
    this.isPrimary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: <Widget>[
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isPrimary ? YanColors.primaryBlue : YanColors.lightBlue,
              border: Border.all(
                color: isPrimary
                    ? YanColors.primaryBlue
                    : YanColors.primaryBlue.withValues(alpha: 0.25),
              ),
            ),
            child: Icon(
              icon,
              size: 22,
              color: isPrimary ? Colors.white : YanColors.primaryBlue,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: YanColors.primaryNavy,
            ),
          ),
        ],
      ),
    );
  }
}

class _LawyerDetailStatCol extends StatelessWidget {
  final String value;
  final String label;
  final IconData icon;
  final Color iconColor;

  const _LawyerDetailStatCol({
    required this.value,
    required this.label,
    required this.icon,
    required this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 15, color: iconColor),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: YanColors.primaryNavy,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: YanColors.mutedText,
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// ZERO-KNOWLEDGE E2EE ENGINE + INSTANT 0.00s REALTIME CHAT & OFFLINE SYNC
// + #ARIZA FILE PICKER, VIEW/SAVE, ACCEPT/REJECT & 5-STAR RATING WORKFLOW
// ============================================================================
enum _ChatMediaType { text, voice, image, video, document, callLog }

/// Structured metadata for an `#ariza` file delivery message.
/// Tracks `arizaId`, `status` ('null' when not responded, 'accepted', 'rejected'),
/// `sentTimeIso`, and original unencrypted file paths.
class _ArizaFileDeliveryMeta {
  final String arizaId;
  final String status; // 'null' (unresponded), 'accepted', 'rejected'
  final String fileName;
  final String storagePath; // Original unwatermarked file path in Supabase Storage
  final String watermarkedStoragePath; // Watermarked inspection file path in Supabase Storage
  final String storageBucket;
  final String localPath;
  final String sentTimeIso;
  final int ratedStars; // 0 = not yet rated, 1..5 = rated by client
  final String rejectionReason;

  const _ArizaFileDeliveryMeta({
    this.arizaId = 'ARZ-1001',
    this.status = 'null',
    required this.fileName,
    this.storagePath = '',
    this.watermarkedStoragePath = '',
    this.storageBucket = 'advocate_licenses',
    this.localPath = '',
    this.sentTimeIso = '',
    this.ratedStars = 0,
    this.rejectionReason = '',
  });

  DateTime? get sentAtDateTime =>
      sentTimeIso.isNotEmpty ? DateTime.tryParse(sentTimeIso)?.toLocal() : null;

  /// Delivery controls unlock once the client accepts (or after 30 minutes if unresponded).
  bool isEffectivelyAccepted(DateTime now) {
    if (status == 'accepted') return true;
    final sentAt = sentAtDateTime;
    if (status == 'null' &&
        sentAt != null &&
        now.difference(sentAt).inMinutes >= 30) {
      return true;
    }
    return false;
  }

  static int _statusRank(String s) {
    if (s == 'accepted') return 2;
    if (s == 'rejected') return 1;
    return 0;
  }

  /// Ensures background profile envelope polling never downgrades `accepted` or `rejected` back to `null`!
  static String? mergeMediaMeta(String? currentMeta, String? incomingMeta) {
    if (incomingMeta == null ||
        incomingMeta.isEmpty ||
        E2eeService.isDecryptionErrorPlaceholder(incomingMeta)) {
      return currentMeta;
    }
    if (currentMeta == null ||
        currentMeta.isEmpty ||
        E2eeService.isDecryptionErrorPlaceholder(currentMeta)) {
      return incomingMeta;
    }
    if (currentMeta.startsWith('ARIZA_FILE_V2|') &&
        incomingMeta.startsWith('ARIZA_FILE_V2|')) {
      final cur = tryParse(currentMeta, '');
      final inc = tryParse(incomingMeta, '');
      if (cur != null && inc != null) {
        final bestStatus = _statusRank(inc.status) >= _statusRank(cur.status)
            ? inc.status
            : cur.status;
        final bestStars = inc.ratedStars > cur.ratedStars
            ? inc.ratedStars
            : cur.ratedStars;
        final bestReason = inc.rejectionReason.isNotEmpty
            ? inc.rejectionReason
            : cur.rejectionReason;
        return cur
            .copyWith(
              status: bestStatus,
              ratedStars: bestStars,
              rejectionReason: bestReason,
              storagePath: inc.storagePath.isNotEmpty
                  ? inc.storagePath
                  : cur.storagePath,
              watermarkedStoragePath: inc.watermarkedStoragePath.isNotEmpty
                  ? inc.watermarkedStoragePath
                  : cur.watermarkedStoragePath,
              storageBucket: inc.storageBucket.isNotEmpty
                  ? inc.storageBucket
                  : cur.storageBucket,
            )
            .encode();
      }
    }
    return incomingMeta;
  }

  String encode() {
    final safeId = Uri.encodeComponent(arizaId);
    final safeName = Uri.encodeComponent(fileName);
    final safeStorage = Uri.encodeComponent(storagePath);
    final safeWmStorage = Uri.encodeComponent(watermarkedStoragePath);
    final safeBucket = Uri.encodeComponent(storageBucket);
    final safeLocal = Uri.encodeComponent(localPath);
    final safeSent = Uri.encodeComponent(sentTimeIso);
    final safeReason = Uri.encodeComponent(rejectionReason);
    return 'ARIZA_FILE_V2|id:$safeId|status:$status|name:$safeName|storage:$safeStorage|wmstorage:$safeWmStorage|bucket:$safeBucket|local:$safeLocal|sent:$safeSent|stars:$ratedStars|reason:$safeReason';
  }

  _ArizaFileDeliveryMeta copyWith({
    String? arizaId,
    String? status,
    String? fileName,
    String? storagePath,
    String? watermarkedStoragePath,
    String? storageBucket,
    String? localPath,
    String? sentTimeIso,
    int? ratedStars,
    String? rejectionReason,
  }) {
    return _ArizaFileDeliveryMeta(
      arizaId: arizaId ?? this.arizaId,
      status: status ?? this.status,
      fileName: fileName ?? this.fileName,
      storagePath: storagePath ?? this.storagePath,
      watermarkedStoragePath:
          watermarkedStoragePath ?? this.watermarkedStoragePath,
      storageBucket: storageBucket ?? this.storageBucket,
      localPath: localPath ?? this.localPath,
      sentTimeIso: sentTimeIso ?? this.sentTimeIso,
      ratedStars: ratedStars ?? this.ratedStars,
      rejectionReason: rejectionReason ?? this.rejectionReason,
    );
  }

  static _ArizaFileDeliveryMeta? tryParse(String? rawMeta, String messageText) {
    if (rawMeta != null && rawMeta.startsWith('ARIZA_FILE_V2|')) {
      final map = <String, String>{};
      for (final part in rawMeta.split('|').skip(1)) {
        final idx = part.indexOf(':');
        if (idx > 0) {
          map[part.substring(0, idx)] = Uri.decodeComponent(
            part.substring(idx + 1),
          );
        }
      }
      final rawStatus = map['status'] ?? 'null';
      return _ArizaFileDeliveryMeta(
        arizaId: map['id']?.isNotEmpty == true ? map['id']! : 'ARZ-1001',
        status: rawStatus == 'pending' ? 'null' : rawStatus,
        fileName: map['name']?.isNotEmpty == true
            ? map['name']!
            : 'Tayyor_Ariza.docx',
        storagePath: map['storage'] ?? '',
        watermarkedStoragePath: map['wmstorage'] ?? '',
        storageBucket: map['bucket']?.isNotEmpty == true
            ? map['bucket']!
            : 'advocate_licenses',
        localPath: map['local'] ?? '',
        sentTimeIso: map['sent'] ?? '',
        ratedStars: int.tryParse(map['stars'] ?? '0') ?? 0,
        rejectionReason: map['reason'] ?? '',
      );
    }
    return null;
  }
}

class _YanE2eeCryptoEngine {
  _YanE2eeCryptoEngine._();

  static const String _prefix = 'E2EEv1:';
  static const String _masterSalt = 'YAN360-ZK-E2EE-UZ-2026-PRIVATE-SALT';
  static const String _envelopeKey = 'yan360_profile_envelope_v2';
  static const String _envelopeSeparator = '||E2EE_ENV:';

  static String normalizeParticipantId(String rawId) {
    var clean = rawId.trim().toLowerCase();
    if (clean.startsWith('yan-')) {
      clean = clean.substring(4);
    }
    clean = clean.replaceAll(RegExp(r'[^a-z0-9]'), '');
    // Keep the full identifier: truncating UUIDs made unrelated users collide.
    return clean.isEmpty ? 'anonuser' : clean;
  }

  static String buildCanonicalRoomKey(String idA, String idB) {
    final normA = normalizeParticipantId(idA);
    final normB = normalizeParticipantId(idB);
    final pair = <String>[normA, normB]..sort();
    return 'room_${pair[0]}__${pair[1]}';
  }

  static List<int> _deriveKeyStream(String roomKey, String nonce, int length) {
    final seedStr = '$_masterSalt|$roomKey|$nonce';
    final seedBytes = utf8.encode(seedStr);
    final out = List<int>.filled(length, 0);
    var state = 0x811C9DC5;
    for (final b in seedBytes) {
      state ^= b;
      state = (state * 0x01000193) & 0xFFFFFFFF;
    }
    for (var i = 0; i < length; i++) {
      state ^= (seedBytes[i % seedBytes.length] + i * 31) & 0xFF;
      state = ((state << 5) | (state >> 27)) & 0xFFFFFFFF;
      state = (state * 0x01000193 + 0x9E3779B9) & 0xFFFFFFFF;
      out[i] = (state ^ (state >> 16)) & 0xFF;
    }
    return out;
  }

  static String encrypt(String plaintext, String roomKey) {
    if (plaintext.startsWith(_prefix)) return plaintext;
    final rnd = Random.secure();
    final nonceBytes = List<int>.generate(8, (_) => rnd.nextInt(256));
    final nonceHex = nonceBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final plainBytes = utf8.encode(plaintext);
    final stream = _deriveKeyStream(roomKey, nonceHex, plainBytes.length);
    final cipherBytes = List<int>.generate(
      plainBytes.length,
      (i) => plainBytes[i] ^ stream[i],
    );
    return '$_prefix$nonceHex:${base64UrlEncode(cipherBytes)}';
  }

  static String decrypt(String payload, String roomKey) {
    if (!payload.startsWith(_prefix)) return payload;
    try {
      final raw = payload.substring(_prefix.length);
      final sepIndex = raw.indexOf(':');
      if (sepIndex <= 0) return payload;
      final nonceHex = raw.substring(0, sepIndex);
      final cipherB64 = raw.substring(sepIndex + 1);
      final cipherBytes = base64Url.decode(cipherB64);
      final stream = _deriveKeyStream(roomKey, nonceHex, cipherBytes.length);
      final plainBytes = List<int>.generate(
        cipherBytes.length,
        (i) => cipherBytes[i] ^ stream[i],
      );
      return utf8.decode(plainBytes, allowMalformed: true);
    } catch (_) {
      return payload;
    }
  }

  static const List<int> _binaryMagic = <int>[
    0x59, 0x41, 0x4E, 0x45, 0x32, 0x45, 0x45, 0x31 // "YANE2EE1"
  ];

  /// Encrypts binary chat file bytes (everything except `#ariza` audit files) using the room E2EE key.
  static Uint8List encryptBytes(List<int> plainBytes, String roomKey) {
    final rnd = Random.secure();
    final nonceBytes = List<int>.generate(8, (_) => rnd.nextInt(256));
    final nonceHex = nonceBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final stream = _deriveKeyStream(roomKey, nonceHex, plainBytes.length);
    final out = Uint8List(_binaryMagic.length + 8 + plainBytes.length);
    for (var i = 0; i < _binaryMagic.length; i++) {
      out[i] = _binaryMagic[i];
    }
    for (var i = 0; i < 8; i++) {
      out[_binaryMagic.length + i] = nonceBytes[i];
    }
    final offset = _binaryMagic.length + 8;
    for (var i = 0; i < plainBytes.length; i++) {
      out[offset + i] = (plainBytes[i] ^ stream[i]) & 0xFF;
    }
    return out;
  }

  /// Decrypts binary chat file bytes on-device using the room E2EE key.
  static Uint8List decryptBytes(Uint8List rawBytes, String roomKey) {
    if (rawBytes.length < _binaryMagic.length + 8) return rawBytes;
    for (var i = 0; i < _binaryMagic.length; i++) {
      if (rawBytes[i] != _binaryMagic[i]) {
        return rawBytes; // Legacy unencrypted fallback
      }
    }
    final nonceBytes = rawBytes.sublist(
      _binaryMagic.length,
      _binaryMagic.length + 8,
    );
    final nonceHex = nonceBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final cipherLen = rawBytes.length - (_binaryMagic.length + 8);
    final stream = _deriveKeyStream(roomKey, nonceHex, cipherLen);
    final plain = Uint8List(cipherLen);
    final offset = _binaryMagic.length + 8;
    for (var i = 0; i < cipherLen; i++) {
      plain[i] = (rawBytes[offset + i] ^ stream[i]) & 0xFF;
    }
    return plain;
  }

  /// Zero-Knowledge E2EEv2 text encryption (X25519 + HKDF-SHA256 + ChaCha20-Poly1305).
  /// Falls back to legacy E2EEv1 only if the peer has not yet upgraded to E2EEv2.
  static Future<String> encryptAsync(String plaintext, String roomKey) async {
    if (plaintext.startsWith(E2eeService.v2TextPrefix) ||
        plaintext.startsWith(_prefix)) {
      return plaintext;
    }
    final v2 = await E2eeService.instance.encryptTextV2(plaintext, roomKey);
    if (v2 != null) return v2;
    return encrypt(plaintext, roomKey);
  }

  /// Decrypts E2EEv2 (ChaCha20-Poly1305) or falls back to read-only E2EEv1.
  static Future<String> decryptAsync(String payload, String roomKey) async {
    if (payload.startsWith(E2eeService.v2TextPrefix)) {
      final v2 = await E2eeService.instance.decryptTextV2(payload, roomKey);
      return v2 ?? payload;
    }
    return decrypt(payload, roomKey);
  }

  /// Zero-Knowledge E2EEv2 binary file encryption (`YANE2EE2`).
  static Future<Uint8List> encryptBytesAsync(
    List<int> plainBytes,
    String roomKey,
  ) async {
    final v2 = await E2eeService.instance.encryptBytesV2(plainBytes, roomKey);
    if (v2 != null) return v2;
    return encryptBytes(plainBytes, roomKey);
  }

  /// Decrypts `YANE2EE2` (ChaCha20-Poly1305) or legacy `YANE2EE1` files.
  static Future<Uint8List> decryptBytesAsync(
    Uint8List rawBytes,
    String roomKey,
  ) async {
    final v2 = await E2eeService.instance.decryptBytesV2(rawBytes, roomKey);
    if (v2 != null) return v2;
    return decryptBytes(rawBytes, roomKey);
  }

  static Map<String, dynamic> decodeProfileEnvelope(String? rawPublicKey) {
    if (rawPublicKey == null || !rawPublicKey.contains(_envelopeSeparator)) {
      return <String, dynamic>{
        'rooms': <String, dynamic>{},
        'ariza_orders': <dynamic>[],
        'advocate_ratings': <dynamic>[],
      };
    }
    try {
      final parts = rawPublicKey.split(_envelopeSeparator);
      if (parts.length < 2) {
        return <String, dynamic>{
          'rooms': <String, dynamic>{},
          'ariza_orders': <dynamic>[],
          'advocate_ratings': <dynamic>[],
        };
      }
      final decrypted = decrypt(parts.last.trim(), _envelopeKey);
      final map = jsonDecode(decrypted);
      if (map is Map) {
        return Map<String, dynamic>.from(map);
      }
    } catch (_) {}
    return <String, dynamic>{
      'rooms': <String, dynamic>{},
      'ariza_orders': <dynamic>[],
      'advocate_ratings': <dynamic>[],
    };
  }

  static String encodeProfileEnvelope(
    String? existingPublicKey,
    Map<String, dynamic> envelope,
  ) {
    var baseKey = 'PUB-X25519-YAN360';
    if (existingPublicKey != null && existingPublicKey.trim().isNotEmpty) {
      baseKey = existingPublicKey.split(_envelopeSeparator).first.trim();
      if (baseKey.isEmpty) baseKey = 'PUB-X25519-YAN360';
    }
    final jsonStr = jsonEncode(envelope);
    final enc = encrypt(jsonStr, _envelopeKey);
    return '$baseKey$_envelopeSeparator$enc';
  }

  static Future<void> updateMyProfileE2eeEnvelope({
    String? roomKey,
    List<Map<String, dynamic>>? myRoomMessages,
    String? lastSeenInRoomIso,
    bool? isOnline,
    Map<String, dynamic>? newAdvocateRatingEntry,
  }) async {
    final authUser = Supabase.instance.client.auth.currentUser;
    if (authUser == null) return;

    try {
      final myRow = await Supabase.instance.client
          .from('profiles')
          .select()
          .eq('id', authUser.id)
          .maybeSingle();

      final existingPubKey = myRow?['public_key']?.toString();
      final env = decodeProfileEnvelope(existingPubKey);

      final nowIso = DateTime.now().toUtc().toIso8601String();
      if (isOnline != null) {
        env['is_online'] = isOnline;
      }
      env['last_seen'] = nowIso;

      // Privacy & Egress Fix: scrub legacy `rooms` chat metadata out of `profiles.public_key`
      // and store all E2EEv2 messages exclusively in participant-only RLS `public.chat_messages`.
      env.remove('rooms');

      if (roomKey != null && myRoomMessages != null && myRoomMessages.isNotEmpty) {
        final trimmed = myRoomMessages.length > 60
            ? myRoomMessages.sublist(myRoomMessages.length - 60)
            : myRoomMessages;
        final uuidRe = RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        );
        final rowsToUpsert = trimmed.where((m) {
          final sid = (m['sender_id']?.toString() ?? '').trim();
          final rid = (m['receiver_id']?.toString() ?? '').trim();
          return sid == authUser.id && uuidRe.hasMatch(sid) && uuidRe.hasMatch(rid);
        }).toList();
        if (rowsToUpsert.isNotEmpty) {
          try {
            await Supabase.instance.client
                .from('chat_messages')
                .upsert(rowsToUpsert, onConflict: 'id');
          } catch (_) {}
        }
      }

      if (newAdvocateRatingEntry != null) {
        final rawList = env['advocate_ratings'];
        final ratingsList = (rawList is List)
            ? List<dynamic>.from(rawList)
            : <dynamic>[];
        ratingsList.add(newAdvocateRatingEntry);
        env['advocate_ratings'] = ratingsList;
      }

      final ordersList = YanRoleDataCatalog.arizaOrders.value
          .where((order) =>
              YanRoleDataCatalog.isSameParticipant(
                order.clientId,
                authUser.id,
              ) ||
              YanRoleDataCatalog.isSameParticipant(
                order.advocateId,
                authUser.id,
              ))
          .take(25)
          .map((e) => e.toJson())
          .toList();
      env['ariza_orders'] = ordersList;

      final newPubKey = encodeProfileEnvelope(existingPubKey, env);
      await Supabase.instance.client
          .from('profiles')
          .update(<String, dynamic>{'public_key': newPubKey})
          .eq('id', authUser.id);
    } catch (_) {}
  }

  static Future<File> _localArizaLedgerFile(String userId) async {
    final safeUserId = normalizeParticipantId(userId);
    return File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}yan360_ariza_orders_$safeUserId.json',
    );
  }

  static String _resolveCurrentUserId() {
    final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
    if (authId.trim().isNotEmpty) return authId.trim();
    return userProfile.value.clientId.trim();
  }

  static ArizaOrderItem _mergeOrderState(
    ArizaOrderItem existing,
    ArizaOrderItem incoming,
  ) {
    if (incoming.clientResponseStatus == 'accepted' || incoming.isCompleted) {
      return incoming;
    }
    if (existing.clientResponseStatus == 'accepted' || existing.isCompleted) {
      return existing;
    }
    if (incoming.clientResponseStatus == 'rejected') {
      return incoming;
    }
    if (existing.clientResponseStatus == 'rejected') {
      return existing;
    }
    if (incoming.arizaSentAt != null && existing.arizaSentAt == null) {
      return incoming;
    }
    return existing;
  }

  static Future<void> persistArizaOrdersLedger() async {
    final userId = _resolveCurrentUserId();
    final scopedOrders = userId.isEmpty
        ? YanRoleDataCatalog.arizaOrders.value
        : YanRoleDataCatalog.arizaOrders.value.where((order) =>
            YanRoleDataCatalog.isSameParticipant(order.clientId, userId) ||
            YanRoleDataCatalog.isSameParticipant(order.advocateId, userId));
    final list = scopedOrders.map((e) => e.toJson()).toList();
    final jsonStr = jsonEncode(list);
    final encryptedPayload = encrypt(jsonStr, _envelopeKey);

    try {
      if (userId.isNotEmpty) {
        final f = await _localArizaLedgerFile(userId);
        await f.writeAsString(encryptedPayload, flush: true);
      }
    } catch (_) {}

    await updateMyProfileE2eeEnvelope();
  }

  static Future<void> syncArizaOrdersLedger() async {
    final userId = _resolveCurrentUserId();
    final byId = <String, ArizaOrderItem>{};
    for (final item in YanRoleDataCatalog.arizaOrders.value) {
      if (userId.isEmpty ||
          YanRoleDataCatalog.isSameParticipant(item.clientId, userId) ||
          YanRoleDataCatalog.isSameParticipant(item.advocateId, userId)) {
        byId[item.id] = item;
      }
    }

    try {
      final f = userId.isEmpty ? null : await _localArizaLedgerFile(userId);
      if (f != null && await f.exists()) {
        final enc = await f.readAsString();
        final dec = decrypt(enc, _envelopeKey);
        final list = jsonDecode(dec);
        if (list is List) {
          for (final raw in list) {
            if (raw is Map) {
              final parsed = ArizaOrderItem.fromJson(
                Map<String, dynamic>.from(raw),
              );
              if (userId.isEmpty ||
                  YanRoleDataCatalog.isSameParticipant(
                    parsed.clientId,
                    userId,
                  ) ||
                  YanRoleDataCatalog.isSameParticipant(
                    parsed.advocateId,
                    userId,
                  )) {
                final existing = byId[parsed.id];
                byId[parsed.id] = existing == null
                    ? parsed
                    : _mergeOrderState(existing, parsed);
              }
            }
          }
        }
      }
    } catch (_) {}

    // Read all profile envelopes so an Advocate receives ArizaOrderItems created by a Client
    // (and a Client receives updates made by an Advocate), strictly filtered to `userId`!
    try {
      final rows = await Supabase.instance.client
          .from('profiles')
          .select('id, public_key');
      for (final rawRow in rows) {
        final map = Map<String, dynamic>.from(rawRow as Map);
        final pubKey = map['public_key']?.toString();
        if (pubKey == null || !pubKey.contains(_envelopeSeparator)) continue;
        final env = decodeProfileEnvelope(pubKey);
        final rawOrders = env['ariza_orders'];
        if (rawOrders is List) {
          for (final item in rawOrders) {
            if (item is Map) {
              final parsed = ArizaOrderItem.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (userId.isNotEmpty &&
                  !(YanRoleDataCatalog.isSameParticipant(
                        parsed.clientId,
                        userId,
                      ) ||
                      YanRoleDataCatalog.isSameParticipant(
                        parsed.advocateId,
                        userId,
                      ))) {
                continue;
              }
              final existing = byId[parsed.id];
              byId[parsed.id] = existing == null
                  ? parsed
                  : _mergeOrderState(existing, parsed);
            }
          }
        }
      }
    } catch (_) {}

    final merged = byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    YanRoleDataCatalog.arizaOrders.value = merged;
  }
}

class _ChatMessageItem {
  final String id;
  final String senderId;
  final String receiverId;
  final String senderName;
  final String text;
  final String encryptedCiphertext;
  final DateTime sentAt;
  final bool isSeen;
  final DateTime? seenAt;
  final _ChatMediaType mediaType;
  final String? mediaMeta;

  const _ChatMessageItem({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.senderName,
    required this.text,
    required this.encryptedCiphertext,
    required this.sentAt,
    this.isSeen = false,
    this.seenAt,
    this.mediaType = _ChatMediaType.text,
    this.mediaMeta,
  });

  bool isMine(String myUserId) =>
      YanRoleDataCatalog.isSameParticipant(senderId, myUserId);

  _ArizaFileDeliveryMeta? get arizaDeliveryMeta =>
      _ArizaFileDeliveryMeta.tryParse(mediaMeta, text);

  bool get isStructuredArizaPackage =>
      (mediaMeta?.startsWith('ARIZA_PACKAGE') ?? false) ||
      text.startsWith('📋 RASMIY ARIZA BUYURTMASI');

  bool get isAutoWelcomeMessage => mediaMeta == 'AUTO_WELCOME';

  String get formattedSentTime {
    final h = sentAt.hour.toString().padLeft(2, '0');
    final m = sentAt.minute.toString().padLeft(2, '0');
    final s = sentAt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String get formattedFullDateTime {
    final d = sentAt.day.toString().padLeft(2, '0');
    final mo = sentAt.month.toString().padLeft(2, '0');
    final y = sentAt.year;
    return '$d.$mo.$y • $formattedSentTime';
  }

  String? get formattedSeenDateTime {
    if (seenAt == null) return null;
    final d = seenAt!.day.toString().padLeft(2, '0');
    final mo = seenAt!.month.toString().padLeft(2, '0');
    final h = seenAt!.hour.toString().padLeft(2, '0');
    final m = seenAt!.minute.toString().padLeft(2, '0');
    final s = seenAt!.second.toString().padLeft(2, '0');
    return '$d.$mo.${seenAt!.year} • $h:$m:$s';
  }

  _ChatMessageItem copyWith({
    bool? isSeen,
    DateTime? seenAt,
    String? encryptedCiphertext,
    String? mediaMeta,
  }) {
    return _ChatMessageItem(
      id: id,
      senderId: senderId,
      receiverId: receiverId,
      senderName: senderName,
      text: text,
      encryptedCiphertext: encryptedCiphertext ?? this.encryptedCiphertext,
      sentAt: sentAt,
      isSeen: isSeen ?? this.isSeen,
      seenAt: seenAt ?? this.seenAt,
      mediaType: mediaType,
      mediaMeta: mediaMeta ?? this.mediaMeta,
    );
  }

  Map<String, dynamic> toServerJson(String roomKey) {
    final rawMediaMeta = mediaMeta;
    final cipher = encryptedCiphertext.isNotEmpty
        ? encryptedCiphertext
        : _YanE2eeCryptoEngine.encrypt(text, roomKey);
    return <String, dynamic>{
      'id': id,
      'room_key': roomKey,
      'sender_id': senderId,
      'receiver_id': receiverId,
      'sender_name': senderName,
      'encrypted_content': cipher,
      'media_type': mediaType.name,
      'media_meta': rawMediaMeta == null
          ? null
          : _YanE2eeCryptoEngine.encrypt(rawMediaMeta, roomKey),
      'is_seen': isSeen,
      'sent_at': sentAt.toUtc().toIso8601String(),
      'seen_at': seenAt?.toUtc().toIso8601String(),
    };
  }

  factory _ChatMessageItem.fromServerJson(
    Map<String, dynamic> map,
    String roomKey,
  ) {
    final rawCipher =
        map['encrypted_content']?.toString() ?? map['content']?.toString() ?? '';
    final decryptedText = _YanE2eeCryptoEngine.decrypt(rawCipher, roomKey);
    final mediaName = map['media_type']?.toString() ?? 'text';
    final resolvedMedia = _ChatMediaType.values.firstWhere(
      (e) => e.name == mediaName,
      orElse: () => _ChatMediaType.text,
    );
    return _ChatMessageItem(
      id:
          map['id']?.toString() ??
          'MSG-${DateTime.now().microsecondsSinceEpoch}',
      senderId: map['sender_id']?.toString() ?? '',
      receiverId: map['receiver_id']?.toString() ?? '',
      senderName: map['sender_name']?.toString() ?? 'Foydalanuvchi',
      text: decryptedText,
      encryptedCiphertext: rawCipher,
      sentAt:
          DateTime.tryParse(
            map['sent_at']?.toString() ?? map['created_at']?.toString() ?? '',
          )?.toLocal() ??
          DateTime.now(),
      isSeen: map['is_seen'] == true,
      seenAt: DateTime.tryParse(map['seen_at']?.toString() ?? '')?.toLocal(),
      mediaType: resolvedMedia,
      mediaMeta: map['media_meta'] == null
          ? null
          : _YanE2eeCryptoEngine.decrypt(
              map['media_meta'].toString(),
              roomKey,
            ),
    );
  }

  Future<Map<String, dynamic>> toServerJsonAsync(String roomKey) async {
    final rawMediaMeta = mediaMeta;
    final cipher = (encryptedCiphertext.isNotEmpty &&
            encryptedCiphertext.startsWith(E2eeService.v2TextPrefix))
        ? encryptedCiphertext
        : await _YanE2eeCryptoEngine.encryptAsync(text, roomKey);
    return <String, dynamic>{
      'id': id,
      'room_key': roomKey,
      'sender_id': senderId,
      'receiver_id': receiverId,
      'sender_name': senderName,
      'encrypted_content': cipher,
      'media_type': mediaType.name,
      'media_meta': rawMediaMeta == null
          ? null
          : await _YanE2eeCryptoEngine.encryptAsync(rawMediaMeta, roomKey),
      'is_seen': isSeen,
      'sent_at': sentAt.toUtc().toIso8601String(),
      'seen_at': seenAt?.toUtc().toIso8601String(),
    };
  }

  static Future<_ChatMessageItem> fromServerJsonAsync(
    Map<String, dynamic> map,
    String roomKey,
  ) async {
    final rawCipher =
        map['encrypted_content']?.toString() ?? map['content']?.toString() ?? '';
    final decryptedText = await _YanE2eeCryptoEngine.decryptAsync(
      rawCipher,
      roomKey,
    );
    final mediaName = map['media_type']?.toString() ?? 'text';
    final resolvedMedia = _ChatMediaType.values.firstWhere(
      (e) => e.name == mediaName,
      orElse: () => _ChatMediaType.text,
    );
    final rawMeta = map['media_meta'];
    final decryptedMeta = rawMeta == null
        ? null
        : await _YanE2eeCryptoEngine.decryptAsync(rawMeta.toString(), roomKey);
    return _ChatMessageItem(
      id: map['id']?.toString() ??
          'MSG-${DateTime.now().microsecondsSinceEpoch}',
      senderId: map['sender_id']?.toString() ?? '',
      receiverId: map['receiver_id']?.toString() ?? '',
      senderName: map['sender_name']?.toString() ?? 'Foydalanuvchi',
      text: decryptedText,
      encryptedCiphertext: rawCipher,
      sentAt: DateTime.tryParse(
            map['sent_at']?.toString() ?? map['created_at']?.toString() ?? '',
          )?.toLocal() ??
          DateTime.now(),
      isSeen: map['is_seen'] == true,
      seenAt: DateTime.tryParse(map['seen_at']?.toString() ?? '')?.toLocal(),
      mediaType: resolvedMedia,
      mediaMeta: decryptedMeta,
    );
  }
}

class AdvocateClientChatPage extends StatefulWidget {
  final LawyerDirectoryProfile lawyer;
  final UserProfileData profile;
  final bool isEmbeddedTab;
  final String? initialCallMode;

  const AdvocateClientChatPage({
    super.key,
    required this.lawyer,
    required this.profile,
    this.isEmbeddedTab = false,
    this.initialCallMode,
  });

  static Future<void> sendArizaPackageAndOpenChat({
    required BuildContext context,
    required LawyerDirectoryProfile advocate,
    required UserProfileData clientProfile,
    required String referenceCode,
    required String subjectTitle,
    required String detailedStatement,
    required List<String> attachmentNames,
    required String formattedCostLabel,
  }) async {
    final authUser = Supabase.instance.client.auth.currentUser;
    final myUserId = (authUser?.id != null && authUser!.id.isNotEmpty)
        ? authUser.id
        : clientProfile.clientId;
    final peerUserId = advocate.id.trim().isNotEmpty
        ? advocate.id.trim()
        : 'peer_${advocate.fullName.toLowerCase().replaceAll(RegExp(r'\s+'), '_')}';
    final roomKey = _YanE2eeCryptoEngine.buildCanonicalRoomKey(
      myUserId,
      peerUserId,
    );

    final now = DateTime.now();
    final deadline = now.add(const Duration(minutes: 30));

    final orderItem = ArizaOrderItem(
      id: referenceCode,
      clientId: myUserId,
      clientName: clientProfile.displayName,
      clientPhone: clientProfile.phone,
      clientRegion: clientProfile.region,
      advocateId: peerUserId,
      advocateName: advocate.fullName,
      categoryType: 'Ariza yozdirish',
      subjectTitle: subjectTitle,
      detailedStatement: detailedStatement,
      attachmentNames: attachmentNames,
      createdAt: now,
      deadlineAt: deadline,
      isCompleted: false,
    );
    YanRoleDataCatalog.upsertArizaOrder(orderItem);

    final docSummary = attachmentNames.isEmpty
        ? 'Hujjat ilova qilinmagan (chatda yuborilishi mumkin)'
        : List<String>.generate(
            attachmentNames.length,
            (i) => '${i + 1}. ${attachmentNames[i]}',
          ).join('\n');

    final deadlineClock =
        '${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')}';

    final structuredText =
        '📋 RASMIY ARIZA BUYURTMASI ($referenceCode)\n'
        '━━━━━━━━━━━━━━━━━━━━━━━━━━\n'
        '01 • MUROJAATCHI MA’LUMOTLARI:\n'
        '• F.I.Sh.: ${clientProfile.displayName}\n'
        '• Telefon: ${clientProfile.phone}\n'
        '• Hudud: ${clientProfile.region}\n\n'
        '02 • ARIZA MAVZUSI:\n'
        '• $subjectTitle\n\n'
        '03 • NIMA SODIR BO‘LGANI (BATAFSIL BAYON):\n'
        '$detailedStatement\n\n'
        '04 • ILOVA QILINGAN HUJJATLAR (${attachmentNames.length} ta):\n'
        '$docSummary\n\n'
        '05 • MUDDAT VA HOLAT:\n'
        '• Tayyor bo‘lish muddati: 30 daqiqa ($deadlineClock gacha)\n'
        '• Xizmat holati: $formattedCostLabel';

    final msg1 = _ChatMessageItem(
      id: 'ARZ-${now.microsecondsSinceEpoch}',
      senderId: myUserId,
      receiverId: peerUserId,
      senderName: clientProfile.displayName,
      text: structuredText,
      encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(
        structuredText,
        roomKey,
      ),
      sentAt: now,
      isSeen: false,
      seenAt: null,
      mediaType: _ChatMediaType.document,
      mediaMeta:
          'ARIZA_PACKAGE|$referenceCode|30 daqiqa ($deadlineClock gacha)',
    );

    final newMessages = <_ChatMessageItem>[msg1];

    for (var i = 0; i < attachmentNames.length; i++) {
      final docTime = now.add(Duration(milliseconds: 12 * (i + 1)));
      final docText =
          '📎 Hujjat #${i + 1}: ${attachmentNames[i]} ($referenceCode)';
      newMessages.add(
        _ChatMessageItem(
          id: 'ARZ-DOC-${docTime.microsecondsSinceEpoch}-$i',
          senderId: myUserId,
          receiverId: peerUserId,
          senderName: clientProfile.displayName,
          text: docText,
          encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(docText, roomKey),
          sentAt: docTime,
          isSeen: false,
          seenAt: null,
          mediaType: _ChatMediaType.image,
          mediaMeta: 'Hujjat #${i + 1} • ${attachmentNames[i]}',
        ),
      );
    }

    final autoReplyTime = now.add(const Duration(milliseconds: 220));
    const autoReplyText =
        'Xizmatimizdan foydalanganingiz uchun rahmat! Murojaatingiz va barcha ma’lumotlaringizni qabul qildim. '
        'Yanada to‘liq va mukammal ariza yozish uchun sizga qo‘shimcha savollar berishim mumkin. '
        'Arizangiz 30 daqiqa ichida tayyor bo‘ladi.';

    final autoWelcomeMsg = _ChatMessageItem(
      id: 'AUTO-WELCOME-${autoReplyTime.microsecondsSinceEpoch}',
      senderId: peerUserId,
      receiverId: myUserId,
      senderName: advocate.fullName,
      text: autoReplyText,
      encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(autoReplyText, roomKey),
      sentAt: autoReplyTime,
      isSeen: true,
      seenAt: autoReplyTime,
      mediaType: _ChatMediaType.text,
      mediaMeta: 'AUTO_WELCOME',
    );
    newMessages.add(autoWelcomeMsg);

    final cacheFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}yan360_$roomKey.json',
    );
    final existingById = <String, Map<String, dynamic>>{};
    try {
      if (await cacheFile.exists()) {
        final raw = await cacheFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && item['id'] != null) {
              existingById[item['id'].toString()] = Map<String, dynamic>.from(
                item,
              );
            }
          }
        }
      }
    } catch (_) {}

    await E2eeService.instance.prepareRoomKey(roomKey, peerUserId);
    for (final m in newMessages) {
      final serverMap = await m.toServerJsonAsync(roomKey);
      existingById[m.id] = serverMap;
    }

    final mergedList = existingById.values.toList();
    try {
      await cacheFile.writeAsString(jsonEncode(mergedList), flush: true);
    } catch (_) {}

    await _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(
      roomKey: roomKey,
      myRoomMessages: mergedList,
      isOnline: true,
    );

    if (!context.mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: advocate,
          profile: clientProfile,
        ),
      ),
    );
  }

  static Future<void> sendConsultationBookingAndOpenChat({
    required BuildContext context,
    required LawyerDirectoryProfile advocate,
    required UserProfileData clientProfile,
    required ConsultationBooking booking,
  }) async {
    final authUser = Supabase.instance.client.auth.currentUser;
    final myUserId = (authUser?.id != null && authUser!.id.isNotEmpty)
        ? authUser.id
        : clientProfile.clientId;
    final peerUserId = advocate.id.trim().isNotEmpty
        ? advocate.id.trim()
        : booking.advocateId;
    final roomKey = _YanE2eeCryptoEngine.buildCanonicalRoomKey(
      myUserId,
      peerUserId,
    );

    final now = DateTime.now();
    final notificationText =
        '📅 RASMIY VIDEO KONSULTATSIYA BAND QILINDI (${booking.id})\n'
        '━━━━━━━━━━━━━━━━━━━━━━━━━━\n'
        '• Advokat: ${advocate.fullName}\n'
        '• Mijoz: ${clientProfile.displayName}\n'
        '• Sana: ${booking.friendlyDateLabel}\n'
        '• Vaqt oralig‘i: ${booking.timeRangeLabel} (Toshkent vaqti)\n'
        '• Davomiyligi: 19 daqiqa (+1 daqiqa tanaffus)\n\n'
        '⏱ Diqqat: “Video qo‘ng‘iroqni boshlash” tugmasi faqat belgilangan ${booking.timeRangeLabel} oralig‘ida faol bo‘ladi. '
        'Muddat tugashi (00:00) bilan video qo‘ng‘iroq har ikki tomon uchun avtomatik yakunlanadi.';

    final bookingMsg = _ChatMessageItem(
      id: 'KNS-MSG-${now.microsecondsSinceEpoch}',
      senderId: myUserId,
      receiverId: peerUserId,
      senderName: clientProfile.displayName,
      text: notificationText,
      encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(
        notificationText,
        roomKey,
      ),
      sentAt: now,
      isSeen: false,
      seenAt: null,
      mediaType: _ChatMediaType.document,
      mediaMeta: booking.encodeChatMeta(),
    );

    final cacheFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}yan360_$roomKey.json',
    );
    final existingById = <String, Map<String, dynamic>>{};
    try {
      if (await cacheFile.exists()) {
        final raw = await cacheFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && item['id'] != null) {
              existingById[item['id'].toString()] = Map<String, dynamic>.from(
                item,
              );
            }
          }
        }
      }
    } catch (_) {}

    await E2eeService.instance.prepareRoomKey(roomKey, peerUserId);
    final serverMap = await bookingMsg.toServerJsonAsync(roomKey);
    existingById[bookingMsg.id] = serverMap;
    final mergedList = existingById.values.toList();
    try {
      await cacheFile.writeAsString(jsonEncode(mergedList), flush: true);
    } catch (_) {}

    await _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(
      roomKey: roomKey,
      myRoomMessages: mergedList,
      isOnline: true,
    );

    try {
      await Supabase.instance.client.from('messages').insert(serverMap);
    } catch (_) {}

    if (!context.mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: advocate,
          profile: clientProfile,
        ),
      ),
    );
  }

  static Future<void> sendContractInvitationAndOpenChat({
    required BuildContext context,
    required LawyerDirectoryProfile peer,
    required UserProfileData myProfile,
    required ContractInvitation invitation,
  }) async {
    final authUser = Supabase.instance.client.auth.currentUser;
    final myUserId = (authUser?.id != null && authUser!.id.isNotEmpty)
        ? authUser.id
        : myProfile.clientId;
    final peerUserId = peer.id.trim().isNotEmpty
        ? peer.id.trim()
        : (invitation.senderRole == 'client'
              ? invitation.advocateId
              : invitation.clientId);
    final roomKey = _YanE2eeCryptoEngine.buildCanonicalRoomKey(
      myUserId,
      peerUserId,
    );

    final now = DateTime.now();
    final msgText =
        '🤝 RASMIY SHARTNOMA TAKLIFI (${invitation.id})\n'
        'Advokat: ${invitation.advocateName} (ID: ${invitation.advocateId})\n'
        'Mijoz: ${invitation.clientName} (ID: ${invitation.clientId})\n'
        'Izoh: ${invitation.caseSummary}';

    final inviteMsg = _ChatMessageItem(
      id: 'INV-MSG-${now.microsecondsSinceEpoch}',
      senderId: myUserId,
      receiverId: peerUserId,
      senderName: myProfile.displayName,
      text: msgText,
      encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(msgText, roomKey),
      sentAt: now,
      isSeen: false,
      seenAt: null,
      mediaType: _ChatMediaType.document,
      mediaMeta: invitation.encodeChatMeta(),
    );

    final cacheFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}yan360_$roomKey.json',
    );
    final existingById = <String, Map<String, dynamic>>{};
    try {
      if (await cacheFile.exists()) {
        final raw = await cacheFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map && item['id'] != null) {
              existingById[item['id'].toString()] = Map<String, dynamic>.from(
                item,
              );
            }
          }
        }
      }
    } catch (_) {}

    await E2eeService.instance.prepareRoomKey(roomKey, peerUserId);
    final serverMap = await inviteMsg.toServerJsonAsync(roomKey);
    existingById[inviteMsg.id] = serverMap;
    final mergedList = existingById.values.toList();
    try {
      await cacheFile.writeAsString(jsonEncode(mergedList), flush: true);
    } catch (_) {}

    await _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(
      roomKey: roomKey,
      myRoomMessages: mergedList,
      isOnline: true,
    );

    try {
      await Supabase.instance.client.from('messages').insert(serverMap);
    } catch (_) {}

    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: peer,
          profile: myProfile,
        ),
      ),
    );
  }

  @override
  State<AdvocateClientChatPage> createState() => _AdvocateClientChatPageState();
}

class _AdvocateClientChatPageState extends State<AdvocateClientChatPage>
    with WidgetsBindingObserver {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _filePicker = ImagePicker();
  final List<_ChatMessageItem> _messages = <_ChatMessageItem>[];

  RealtimeChannel? _roomChannel;
  Timer? _offlinePollAndHeartbeatTimer;
  Timer? _uiCountdownTicker;
  late final String _myUserId;
  late final String _peerUserId;
  late final String _roomKey;

  bool _isMyAppInForeground = true;
  bool _isPeerOnline = false;
  DateTime? _peerLastSeen;
  DateTime? _lastPeerRealtimePingAt;
  bool _isSyncingHistory = true;
  bool _isPollingProfiles = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final authUser = Supabase.instance.client.auth.currentUser;
    _myUserId = (authUser?.id != null && authUser!.id.isNotEmpty)
        ? authUser.id
        : widget.profile.clientId;
    _peerUserId = widget.lawyer.id.trim().isNotEmpty
        ? widget.lawyer.id.trim()
        : 'peer_${widget.lawyer.fullName.toLowerCase().replaceAll(RegExp(r'\s+'), '_')}';
    _roomKey = _YanE2eeCryptoEngine.buildCanonicalRoomKey(_myUserId, _peerUserId);
    YanUnreadChatTracker.instance.setActiveChatPeer(_peerUserId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      YanUnreadChatTracker.instance.markSenderAsRead(_peerUserId);
    });

    _initRealtimeZeroLagChannel();
    _bootstrapE2eeV2AndLoadHistory();
    _YanE2eeCryptoEngine.syncArizaOrdersLedger();

    _uiCountdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _isMyAppInForeground) {
        setState(() {});
      }
    });

    _offlinePollAndHeartbeatTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        if (!mounted) return;
        if (_isMyAppInForeground) {
          _broadcastMyPresence(isOnline: true, requestAck: false);
          _syncOfflineMessagesFromProfilesEnvelopes();
        }
        if (_isPeerOnline &&
            _lastPeerRealtimePingAt != null &&
            DateTime.now().difference(_lastPeerRealtimePingAt!).inSeconds >
                10) {
          setState(() {
            _isPeerOnline = false;
            _peerLastSeen = DateTime.now();
          });
        }
      },
    );

    if (widget.initialCallMode != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _startE2eeCall(isVideo: widget.initialCallMode == 'video');
        }
      });
    }
  }

  @override
  void dispose() {
    YanUnreadChatTracker.instance.setActiveChatPeer(null);
    _uiCountdownTicker?.cancel();
    _offlinePollAndHeartbeatTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _broadcastMyPresence(isOnline: false);
    _syncMyRoomStateToProfileEnvelope(isOnline: false);
    if (_roomChannel != null) {
      Supabase.instance.client.removeChannel(_roomChannel!);
    }
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inApp = state == AppLifecycleState.resumed;
    if (_isMyAppInForeground != inApp) {
      setState(() => _isMyAppInForeground = inApp);
      _broadcastMyPresence(isOnline: inApp, requestAck: inApp);
      _syncMyRoomStateToProfileEnvelope(isOnline: inApp);
      if (inApp) {
        YanUnreadChatTracker.instance.setActiveChatPeer(_peerUserId);
        _requestPeerHistorySync();
        _syncOfflineMessagesFromProfilesEnvelopes();
        _markAllIncomingAsSeen();
      } else {
        YanUnreadChatTracker.instance.setActiveChatPeer(null);
      }
    }
  }

  bool _isE2eeV2Active = false;

  Future<void> _bootstrapE2eeV2AndLoadHistory() async {
    await E2eeService.instance.ensureInitialized();
    if (!mounted) return;
    final ready = await E2eeService.instance.prepareRoomKey(
      _roomKey,
      _peerUserId,
      forceRefresh: true,
    );
    if (mounted) {
      setState(() => _isE2eeV2Active = ready);
    }
    await _loadCrossDeviceEncryptedHistory();
  }

  void _initRealtimeZeroLagChannel() {
    try {
      final channel = Supabase.instance.client.channel(
        'yan360_e2ee_$_roomKey',
        opts: const RealtimeChannelConfig(self: false, ack: false),
      );

      channel
          .onBroadcast(
            event: 'e2ee_msg',
            callback: (payload) async {
              if (!mounted) return;
              await E2eeService.instance.prepareRoomKey(_roomKey, _peerUserId);
              final msg = await _ChatMessageItem.fromServerJsonAsync(payload, _roomKey);
              if (!mounted) return;
              if (!_belongsToThisRoom(msg)) return;
              final idx = _messages.indexWhere((m) => m.id == msg.id);
              if (idx < 0) {
                final resolved = (_isMyAppInForeground && !msg.isMine(_myUserId))
                    ? msg.copyWith(isSeen: true, seenAt: DateTime.now())
                    : msg;
                setState(() {
                  _messages.add(resolved);
                  _messages.sort((a, b) => a.sentAt.compareTo(b.sentAt));
                  _isPeerOnline = true;
                  _lastPeerRealtimePingAt = DateTime.now();
                  _peerLastSeen = DateTime.now();
                });
                _scrollToBottomInstant();
                _saveLocalEncryptedCache();
                if (_isMyAppInForeground && !msg.isMine(_myUserId)) {
                  _sendSeenReceipt(<String>[msg.id]);
                }
              } else {
                final mergedMeta = _ArizaFileDeliveryMeta.mergeMediaMeta(
                  _messages[idx].mediaMeta,
                  msg.mediaMeta,
                );
                setState(() {
                  _messages[idx] = msg.copyWith(mediaMeta: mergedMeta);
                });
                _saveLocalEncryptedCache();
              }
            },
          )
          .onBroadcast(
            event: 'e2ee_ariza_decision',
            callback: (payload) {
              if (!mounted) return;
              final msgId = payload['message_id']?.toString() ?? '';
              final newMeta = payload['media_meta']?.toString() ?? '';
              final decision = payload['decision']?.toString() ?? '';
              final idx = _messages.indexWhere((m) => m.id == msgId);
              if (idx >= 0 && newMeta.isNotEmpty) {
                setState(() {
                  _messages[idx] = _messages[idx].copyWith(mediaMeta: newMeta);
                });
                _saveLocalEncryptedCache();
                _syncMyRoomStateToProfileEnvelope();
              }
              if (decision == 'rejected') {
                final reason = payload['rejection_reason']?.toString() ?? '';
                final isAdvocate =
                    widget.profile.roleType == UserRole.advokat ||
                    widget.profile.roleType == UserRole.yordamchi;
                YanRoleDataCatalog.markArizaRejectedByClient(
                  clientId: isAdvocate ? _peerUserId : _myUserId,
                  advocateId: isAdvocate ? _myUserId : _peerUserId,
                  rejectionReason: reason,
                );
              } else if (decision == 'accepted') {
                final isAdvocate =
                    widget.profile.roleType == UserRole.advokat ||
                    widget.profile.roleType == UserRole.yordamchi;
                YanRoleDataCatalog.markArizaCompletedByHashtag(
                  clientId: isAdvocate ? _peerUserId : _myUserId,
                  advocateId: isAdvocate ? _myUserId : _peerUserId,
                  advocateName: isAdvocate
                      ? widget.profile.displayName
                      : widget.lawyer.fullName,
                  arizaContent: 'Ariza qabul qilindi',
                  attachmentMeta: newMeta,
                );
              }
              final stars = (payload['rated_stars'] as num?)?.toInt() ?? 0;
              if (stars >= 1 && stars <= 5) {
                final advId = payload['advocate_id']?.toString() ?? _myUserId;
                final advName =
                    payload['advocate_name']?.toString() ??
                    widget.profile.displayName;
                final clientName =
                    payload['client_name']?.toString() ?? 'Mijoz';
                YanRoleDataCatalog.applyAdvocateStarRating(
                  advocateId: advId,
                  advocateName: advName,
                  stars: stars,
                  clientName: clientName,
                  ratingId: payload['ariza_id']?.toString() ?? '',
                );
              }
            },
          )
          .onBroadcast(
            event: 'e2ee_sync_request',
            callback: (payload) {
              if (!mounted) return;
              final reqId = payload['requester_id']?.toString() ?? '';
              if (reqId.isNotEmpty &&
                  _YanE2eeCryptoEngine.normalizeParticipantId(reqId) !=
                      _YanE2eeCryptoEngine.normalizeParticipantId(_myUserId)) {
                setState(() {
                  _isPeerOnline = true;
                  _lastPeerRealtimePingAt = DateTime.now();
                  _peerLastSeen = DateTime.now();
                });
                _broadcastMyEncryptedHistoryBundle();
              }
            },
          )
          .onBroadcast(
            event: 'e2ee_history_bundle',
            callback: (payload) async {
              if (!mounted) return;
              final rawList = payload['messages'];
              if (rawList is! List) return;
              var changed = false;
              final newlySeenIds = <String>[];
              final now = DateTime.now();

              for (final item in rawList) {
                if (item is Map) {
                  final incoming = await _ChatMessageItem.fromServerJsonAsync(
                    Map<String, dynamic>.from(item),
                    _roomKey,
                  );
                  if (!_belongsToThisRoom(incoming)) continue;
                  final idx = _messages.indexWhere((m) => m.id == incoming.id);
                  if (idx < 0) {
                    final resolved =
                        (_isMyAppInForeground && !incoming.isMine(_myUserId))
                        ? incoming.copyWith(isSeen: true, seenAt: now)
                        : incoming;
                    _messages.add(resolved);
                    if (_isMyAppInForeground && !incoming.isMine(_myUserId)) {
                      newlySeenIds.add(incoming.id);
                    }
                    changed = true;
                  } else {
                    if (!_messages[idx].isSeen && incoming.isSeen) {
                      _messages[idx] = _messages[idx].copyWith(
                        isSeen: true,
                        seenAt: incoming.seenAt ?? now,
                      );
                      changed = true;
                    }
                    final mergedMeta = _ArizaFileDeliveryMeta.mergeMediaMeta(
                      _messages[idx].mediaMeta,
                      incoming.mediaMeta,
                    );
                    if (mergedMeta != _messages[idx].mediaMeta) {
                      _messages[idx] = _messages[idx].copyWith(
                        mediaMeta: mergedMeta,
                      );
                      changed = true;
                    }
                  }
                }
              }

              if (changed && mounted) {
                setState(() {
                  _messages.sort((a, b) => a.sentAt.compareTo(b.sentAt));
                });
                _scrollToBottomInstant();
                _saveLocalEncryptedCache();
                if (newlySeenIds.isNotEmpty) {
                  _sendSeenReceipt(newlySeenIds);
                }
              }
            },
          )
          .onBroadcast(
            event: 'e2ee_seen',
            callback: (payload) {
              if (!mounted) return;
              final seenAt =
                  DateTime.tryParse(payload['seen_at']?.toString() ?? '')
                      ?.toLocal() ??
                  DateTime.now();
              final idsRaw = payload['message_ids'];
              final idSet = <String>{};
              if (idsRaw is List) {
                for (final item in idsRaw) {
                  idSet.add(item.toString());
                }
              }
              setState(() {
                for (var i = 0; i < _messages.length; i++) {
                  final m = _messages[i];
                  if (m.isMine(_myUserId) &&
                      (!m.isSeen || idSet.isEmpty || idSet.contains(m.id))) {
                    _messages[i] = m.copyWith(isSeen: true, seenAt: seenAt);
                  }
                }
              });
              _saveLocalEncryptedCache();
              _syncMyRoomStateToProfileEnvelope();
            },
          )
          .onBroadcast(
            event: 'presence_state',
            callback: (payload) {
              if (!mounted) return;
              final sender = payload['user_id']?.toString() ?? '';
              if (sender.isNotEmpty &&
                  _YanE2eeCryptoEngine.normalizeParticipantId(sender) !=
                      _YanE2eeCryptoEngine.normalizeParticipantId(_myUserId)) {
                final online = payload['is_online'] == true;
                final ts =
                    DateTime.tryParse(payload['timestamp']?.toString() ?? '')
                        ?.toLocal() ??
                    DateTime.now();
                setState(() {
                  _isPeerOnline = online;
                  if (online) _lastPeerRealtimePingAt = DateTime.now();
                  _peerLastSeen = ts;
                });
                if (online && payload['request_ack'] == true) {
                  _broadcastMyPresence(
                    isOnline: _isMyAppInForeground,
                    requestAck: false,
                  );
                  _broadcastMyEncryptedHistoryBundle();
                }
              }
            },
          )
          .onBroadcast(
            event: 'call_signal',
            callback: (payload) {
              if (!mounted) return;
              _YanGlobalCallCenter.instance.handleIncomingSignalPayload(
                Map<String, dynamic>.from(payload),
                myUserIdOverride: _myUserId,
              );
            },
          )
          .subscribe((status, error) {
            if (status == RealtimeSubscribeStatus.subscribed) {
              _broadcastMyPresence(
                isOnline: _isMyAppInForeground,
                requestAck: true,
              );
              _requestPeerHistorySync();
              _broadcastMyEncryptedHistoryBundle();
              _markAllIncomingAsSeen();
            }
          });

      _roomChannel = channel;
    } catch (_) {}
  }

  Future<void> _requestPeerHistorySync() async {
    try {
      await _roomChannel?.sendBroadcastMessage(
        event: 'e2ee_sync_request',
        payload: <String, dynamic>{
          'requester_id': _myUserId,
          'timestamp': DateTime.now().toUtc().toIso8601String(),
        },
      );
    } catch (_) {}
  }

  Future<void> _broadcastMyEncryptedHistoryBundle() async {
    if (_messages.isEmpty) return;
    try {
      final list = await Future.wait(_messages.map((m) => m.toServerJsonAsync(_roomKey)));
      await _roomChannel?.sendBroadcastMessage(
        event: 'e2ee_history_bundle',
        payload: <String, dynamic>{
          'sender_id': _myUserId,
          'messages': list,
        },
      );
    } catch (_) {}
  }

  Future<void> _broadcastMyPresence({
    required bool isOnline,
    bool requestAck = false,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      await _roomChannel?.sendBroadcastMessage(
        event: 'presence_state',
        payload: <String, dynamic>{
          'user_id': _myUserId,
          'user_name': widget.profile.displayName,
          'is_online': isOnline,
          'timestamp': nowIso,
          'request_ack': requestAck,
        },
      );
    } catch (_) {}
  }

  Future<File> _localRoomCacheFile() async {
    final dir = Directory.systemTemp;
    return File('${dir.path}${Platform.pathSeparator}yan360_$_roomKey.json');
  }

  Future<void> _saveLocalEncryptedCache() async {
    try {
      final f = await _localRoomCacheFile();
      final list = await Future.wait(_messages.map((m) => m.toServerJsonAsync(_roomKey)));
      await f.writeAsString(jsonEncode(list), flush: true);
    } catch (_) {}
  }

  Future<void> _syncMyRoomStateToProfileEnvelope({
    bool? isOnline,
    Map<String, dynamic>? newAdvocateRatingEntry,
  }) async {
    final validMessages = _messages.where((m) =>
        !E2eeService.isDecryptionErrorPlaceholder(m.text) &&
        !E2eeService.isDecryptionErrorPlaceholder(m.mediaMeta));
    final list = await Future.wait(validMessages.map((m) => m.toServerJsonAsync(_roomKey)));
    final nowIso = DateTime.now().toUtc().toIso8601String();
    await _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(
      roomKey: _roomKey,
      myRoomMessages: list,
      lastSeenInRoomIso: _isMyAppInForeground ? nowIso : null,
      isOnline: isOnline ?? _isMyAppInForeground,
      newAdvocateRatingEntry: newAdvocateRatingEntry,
    );
  }

  Future<void> _syncOfflineMessagesFromProfilesEnvelopes() async {
    if (_isPollingProfiles) return;
    _isPollingProfiles = true;
    try {
      var changed = false;
      final newlySeenIncomingIds = <String>[];
      final now = DateTime.now();
      final normPeer = _YanE2eeCryptoEngine.normalizeParticipantId(_peerUserId);

      // 1. Primary source: participant-only RLS `public.chat_messages` table
      try {
        final dbMsgs = await Supabase.instance.client
            .from('chat_messages')
            .select()
            .eq('room_key', _roomKey)
            .order('sent_at', ascending: true)
            .limit(100);
        for (final item in dbMsgs) {
          if (item is Map) {
            final incoming = await _ChatMessageItem.fromServerJsonAsync(
              Map<String, dynamic>.from(item),
              _roomKey,
            );
            if (!_belongsToThisRoom(incoming)) continue;
            final idx = _messages.indexWhere((m) => m.id == incoming.id);
            if (idx < 0) {
              final resolved =
                  (_isMyAppInForeground && !incoming.isMine(_myUserId))
                  ? incoming.copyWith(isSeen: true, seenAt: now)
                  : incoming;
              _messages.add(resolved);
              if (_isMyAppInForeground && !incoming.isMine(_myUserId)) {
                newlySeenIncomingIds.add(incoming.id);
              }
              changed = true;
            } else {
              if (!_messages[idx].isSeen && incoming.isSeen) {
                _messages[idx] = _messages[idx].copyWith(
                  isSeen: true,
                  seenAt: incoming.seenAt ?? now,
                );
                changed = true;
              }
              final mergedMeta = _ArizaFileDeliveryMeta.mergeMediaMeta(
                _messages[idx].mediaMeta,
                incoming.mediaMeta,
              );
              if (mergedMeta != _messages[idx].mediaMeta) {
                _messages[idx] = _messages[idx].copyWith(
                  mediaMeta: mergedMeta,
                );
                changed = true;
              }
            }
          }
        }
      } catch (_) {}

      // 2. Lightweight peer presence lookup from `profiles`
      final rows = await Supabase.instance.client
          .from('profiles')
          .select('id, public_key')
          .inFilter('id', <String>[_myUserId, _peerUserId]);

      for (final rawRow in rows) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        final rowId = row['id']?.toString() ?? '';
        final normRowId = _YanE2eeCryptoEngine.normalizeParticipantId(rowId);
        final pubKey = row['public_key']?.toString();
        if (pubKey == null ||
            !pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
          continue;
        }

        final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);

        if (normRowId == normPeer) {
          final envLastSeen = DateTime.tryParse(
            env['last_seen']?.toString() ?? '',
          )?.toLocal();
          final envOnline = env['is_online'] == true;
          if (envLastSeen != null) {
            final isRecent =
                DateTime.now().difference(envLastSeen).inSeconds <= 75;
            if (mounted && (_lastPeerRealtimePingAt == null)) {
              setState(() {
                _isPeerOnline = envOnline && isRecent;
                _peerLastSeen = envLastSeen;
              });
            }
          }
        }

        final roomsRaw = env['rooms'];
        if (roomsRaw is! Map) continue;
        final roomDataRaw = roomsRaw[_roomKey];
        if (roomDataRaw is! Map) continue;
        final roomData = Map<String, dynamic>.from(roomDataRaw);

        if (normRowId == normPeer) {
          final peerSeenAt = DateTime.tryParse(
            roomData['last_seen_by_me']?.toString() ?? '',
          )?.toLocal();
          if (peerSeenAt != null) {
            for (var i = 0; i < _messages.length; i++) {
              final m = _messages[i];
              if (m.isMine(_myUserId) &&
                  !m.isSeen &&
                  !m.sentAt.isAfter(
                    peerSeenAt.add(const Duration(seconds: 2)),
                  )) {
                _messages[i] = m.copyWith(isSeen: true, seenAt: peerSeenAt);
                changed = true;
              }
            }
          }
        }

        final rawMsgs = roomData['messages'];
        if (rawMsgs is List) {
          for (final item in rawMsgs) {
            if (item is Map) {
              final incoming = await _ChatMessageItem.fromServerJsonAsync(
                Map<String, dynamic>.from(item),
                _roomKey,
              );
              if (!_belongsToThisRoom(incoming)) continue;
              final idx = _messages.indexWhere((m) => m.id == incoming.id);
              if (idx < 0) {
                final resolved =
                    (_isMyAppInForeground && !incoming.isMine(_myUserId))
                    ? incoming.copyWith(isSeen: true, seenAt: now)
                    : incoming;
                _messages.add(resolved);
                if (_isMyAppInForeground && !incoming.isMine(_myUserId)) {
                  newlySeenIncomingIds.add(incoming.id);
                }
                changed = true;
              } else {
                if (!_messages[idx].isSeen && incoming.isSeen) {
                  _messages[idx] = _messages[idx].copyWith(
                    isSeen: true,
                    seenAt: incoming.seenAt ?? now,
                  );
                  changed = true;
                }
                final mergedMeta = _ArizaFileDeliveryMeta.mergeMediaMeta(
                  _messages[idx].mediaMeta,
                  incoming.mediaMeta,
                );
                if (mergedMeta != _messages[idx].mediaMeta) {
                  _messages[idx] = _messages[idx].copyWith(
                    mediaMeta: mergedMeta,
                  );
                  changed = true;
                }
              }
            }
          }
        }
      }

      // Also sync ariza status from `public.arizas` table so status ('accepted' / 'rejected')
      // is authoritative even if a profile envelope was stale
      try {
        for (var i = 0; i < _messages.length; i++) {
          final meta = _messages[i].arizaDeliveryMeta;
          if (meta != null && meta.arizaId.isNotEmpty) {
            final dbRow = await Supabase.instance.client
                .from('arizas')
                .select('status')
                .eq('ariza_id', meta.arizaId)
                .maybeSingle();
            final dbStatus = dbRow?['status']?.toString();
            if (dbStatus != null &&
                (dbStatus == 'accepted' || dbStatus == 'rejected') &&
                meta.status != dbStatus) {
              final nextMeta = meta.copyWith(status: dbStatus).encode();
              _messages[i] = _messages[i].copyWith(mediaMeta: nextMeta);
              changed = true;
            }
          }
        }
      } catch (_) {}

      await _YanE2eeCryptoEngine.syncArizaOrdersLedger();

      if (changed && mounted) {
        setState(() {
          _messages.sort((a, b) => a.sentAt.compareTo(b.sentAt));
        });
        _scrollToBottomInstant();
        _saveLocalEncryptedCache();
        if (newlySeenIncomingIds.isNotEmpty) {
          _sendSeenReceipt(newlySeenIncomingIds);
        } else {
          _syncMyRoomStateToProfileEnvelope();
        }
      }
    } catch (_) {
    } finally {
      _isPollingProfiles = false;
    }
  }

  Future<void> _loadCrossDeviceEncryptedHistory() async {
    final byId = <String, _ChatMessageItem>{};

    try {
      final localFile = await _localRoomCacheFile();
      if (await localFile.exists()) {
        final raw = await localFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final msg = await _ChatMessageItem.fromServerJsonAsync(
                Map<String, dynamic>.from(item),
                _roomKey,
              );
              if (!_belongsToThisRoom(msg)) continue;
              byId[msg.id] = msg;
            }
          }
        }
      }
    } catch (_) {}

    if (byId.isNotEmpty && mounted) {
      final sorted = byId.values.toList()
        ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
      setState(() {
        _messages
          ..clear()
          ..addAll(sorted);
        _isSyncingHistory = false;
      });
      _scrollToBottomInstant();
    }

    await _syncOfflineMessagesFromProfilesEnvelopes();

    for (final m in _messages) {
      byId[m.id] = m;
    }

    if (byId.isEmpty) {
      final welcomeText =
          'Assalomu alaykum, ${widget.profile.displayName}! Men ${widget.lawyer.fullName}. YAN360 himoyalangan chat orqali savolingiz va hujjatlaringizni yuborishingiz mumkin.';
      final welcomeTime = DateTime.now();
      final welcomeId = 'WELCOME-$_roomKey';
      byId[welcomeId] = _ChatMessageItem(
        id: welcomeId,
        senderId: _peerUserId,
        receiverId: _myUserId,
        senderName: widget.lawyer.fullName,
        text: welcomeText,
        encryptedCiphertext: _YanE2eeCryptoEngine.encrypt(
          welcomeText,
          _roomKey,
        ),
        sentAt: welcomeTime,
        isSeen: true,
        seenAt: welcomeTime,
      );
    }

    if (!mounted) return;
    final merged = byId.values.toList()
      ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    setState(() {
      _messages
        ..clear()
        ..addAll(merged);
      _isSyncingHistory = false;
    });
    _scrollToBottomInstant();
    _markAllIncomingAsSeen();
    _saveLocalEncryptedCache();
    _syncMyRoomStateToProfileEnvelope(isOnline: true);
    _broadcastMyEncryptedHistoryBundle();
  }

  void _markAllIncomingAsSeen() {
    if (!_isMyAppInForeground) return;
    final unseenIncomingIds = <String>[];
    final now = DateTime.now();
    var changed = false;
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if (!m.isMine(_myUserId) && !m.isSeen) {
        _messages[i] = m.copyWith(isSeen: true, seenAt: now);
        unseenIncomingIds.add(m.id);
        changed = true;
      }
    }
    if (changed && mounted) {
      setState(() {});
      _sendSeenReceipt(unseenIncomingIds);
      _saveLocalEncryptedCache();
    }
    YanUnreadChatTracker.instance.markSenderAsRead(_peerUserId);
  }

  Future<void> _sendSeenReceipt(List<String> messageIds) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      await _roomChannel?.sendBroadcastMessage(
        event: 'e2ee_seen',
        payload: <String, dynamic>{
          'reader_id': _myUserId,
          'seen_at': nowIso,
          'message_ids': messageIds,
        },
      );
    } catch (_) {}

    if (messageIds.isNotEmpty) {
      try {
        await Supabase.instance.client
            .from('chat_messages')
            .update(<String, dynamic>{'is_seen': true, 'seen_at': nowIso})
            .inFilter('id', messageIds);
      } catch (_) {}
    }

    await _syncMyRoomStateToProfileEnvelope(isOnline: true);
  }

  void _scrollToBottomInstant() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  void _sendMessage() {
    final txt = _msgController.text.trim();
    if (txt.isEmpty) return;
    _msgController.clear();

    // If the user typed #ariza in the message text, open the file picker first
    // so they can attach the completed ariza file from storage or gallery!
    if (txt.toLowerCase().contains('#ariza')) {
      _openReadyArizaFileDeliveryModal(initialCaption: txt);
      return;
    }

    _dispatchInstantEncryptedMessage(
      text: txt,
      mediaType: _ChatMediaType.text,
    );
  }

  Future<void> _dispatchInstantEncryptedMessage({
    required String text,
    _ChatMediaType mediaType = _ChatMediaType.text,
    String? mediaMeta,
  }) async {
    final now = DateTime.now();
    final msgId =
        'MSG-${now.microsecondsSinceEpoch}-${_myUserId.hashCode.abs()}';
    await E2eeService.instance.prepareRoomKey(_roomKey, _peerUserId);
    final cipher = await _YanE2eeCryptoEngine.encryptAsync(text, _roomKey);

    final newMsg = _ChatMessageItem(
      id: msgId,
      senderId: _myUserId,
      receiverId: _peerUserId,
      senderName: widget.profile.displayName,
      text: text,
      encryptedCiphertext: cipher,
      sentAt: now,
      isSeen: false,
      seenAt: null,
      mediaType: mediaType,
      mediaMeta: mediaMeta,
    );

    if (!mounted) return;
    setState(() {
      _messages.add(newMsg);
    });
    _scrollToBottomInstant();

    final payload = await newMsg.toServerJsonAsync(_roomKey);
    _roomChannel?.sendBroadcastMessage(
      event: 'e2ee_msg',
      payload: payload,
    );
    _saveLocalEncryptedCache();
    _syncMyRoomStateToProfileEnvelope(isOnline: true);
    PushNotificationService.instance.notifyUser(
      targetUserId: _peerUserId,
      title: widget.profile.displayName.trim().isEmpty
          ? 'YAN360'
          : widget.profile.displayName.trim(),
      body: newMsg.mediaType == _ChatMediaType.text
          ? 'Sizga yangi xabar yubordi'
          : newMsg.mediaType == _ChatMediaType.voice
              ? 'Ovozli xabar yubordi'
              : newMsg.mediaType == _ChatMediaType.image
                  ? 'Rasm yubordi'
                  : 'Yangi hujjat yubordi',
      data: <String, String>{
        'type': 'chat_message',
        'room_key': _roomKey,
        'sender_id': _myUserId,
      },
    );
  }

  // ==========================================================================
  // #ARIZA FILE PICKER (STORAGE / GALLERY / CAMERA) + SUPABASE 5-COLUMN DB SAVE
  // + YAN360 WATERMARK IN-APP PREVIEW (BEFORE ACCEPT) + SAVE & SHARE (AFTER ACCEPT)
  // ==========================================================================

  /// Saves or updates the provided ariza in Supabase `public.arizas` with the
  /// exact 5 required columns:
  /// `ariza_id`, `advocate_id`, `client_id`, `sent_time`, `status` ('accepted', 'rejected', or null).
  Future<void> _upsertArizaRecordInSupabase({
    required String arizaId,
    required String advocateId,
    required String clientId,
    required String sentTimeIso,
    required String? status, // null, 'accepted', or 'rejected'
  }) async {
    try {
      await Supabase.instance.client.from('arizas').upsert(<String, dynamic>{
        'ariza_id': arizaId,
        'advocate_id': advocateId,
        'client_id': clientId,
        'sent_time': sentTimeIso,
        'status': status,
      });
    } catch (_) {}
  }

  Future<void> _updateArizaStatusInSupabase({
    required String arizaId,
    required String status, // 'accepted' or 'rejected'
  }) async {
    try {
      await Supabase.instance.client
          .from('arizas')
          .update(<String, dynamic>{'status': status})
          .eq('ariza_id', arizaId);
    } catch (_) {}
  }

  Future<File?> _materializePickedFile(PlatformFile picked) async {
    if (picked.path != null && File(picked.path!).existsSync()) {
      return File(picked.path!);
    }
    final bytes = picked.bytes;
    if (bytes == null) return null;
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}${Platform.pathSeparator}${picked.name}';
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  bool _belongsToThisRoom(_ChatMessageItem message) {
    final sMine = YanRoleDataCatalog.isSameParticipant(
      message.senderId,
      _myUserId,
    );
    final rPeer = YanRoleDataCatalog.isSameParticipant(
      message.receiverId,
      _peerUserId,
    );
    final sPeer = YanRoleDataCatalog.isSameParticipant(
      message.senderId,
      _peerUserId,
    );
    final rMine = YanRoleDataCatalog.isSameParticipant(
      message.receiverId,
      _myUserId,
    );
    return (sMine && rPeer) || (sPeer && rMine);
  }

  Future<PlatformFile?> _pickAnyDeviceFile() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      withData: true,
      type: FileType.any,
    );
    return result?.files.single;
  }

  static Map<String, String>? _parseChatFileMeta(String? raw) {
    if (raw == null || !raw.startsWith('CHAT_FILE_V1|')) return null;
    final values = <String, String>{};
    for (final part in raw.split('|').skip(1)) {
      final index = part.indexOf(':');
      if (index > 0) {
        values[part.substring(0, index)] =
            Uri.decodeComponent(part.substring(index + 1));
      }
    }
    return values;
  }

  Future<void> _pickAndSendChatFile() async {
    try {
      final picked = await _pickAnyDeviceFile();
      if (picked == null) return;
      final path = picked.path;
      final bytes = picked.bytes ??
          (path == null
              ? throw StateError('Fayl ma’lumoti olinmadi')
              : await File(path).readAsBytes());
      final extension = picked.extension?.toLowerCase() ?? '';
      final mediaType = <String>{'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'}
              .contains(extension)
          ? _ChatMediaType.image
          : extension == 'mp4' || extension == 'mov'
          ? _ChatMediaType.video
          : _ChatMediaType.document;
      final cleanName = picked.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final objectPath =
          'chat_e2ee/$_roomKey/${DateTime.now().microsecondsSinceEpoch}_$cleanName.e2ee';

      // Encrypt regular chat files on-device with E2EE before uploading so ONLY #ariza files
      // are accessible to the firm in plaintext!
      await E2eeService.instance.prepareRoomKey(_roomKey, _peerUserId);
      final encryptedBytes = await _YanE2eeCryptoEngine.encryptBytesAsync(bytes, _roomKey);
      var storageBucket = 'chat_media';
      try {
        await Supabase.instance.client.storage
            .from(storageBucket)
            .uploadBinary(
              objectPath,
              encryptedBytes,
              fileOptions: const FileOptions(upsert: true),
            );
      } catch (_) {
        storageBucket = 'advocate_licenses';
        await Supabase.instance.client.storage
            .from(storageBucket)
            .uploadBinary(
              objectPath,
              encryptedBytes,
              fileOptions: const FileOptions(upsert: true),
            );
      }

      final mimeType = extension.isEmpty
          ? 'application/octet-stream'
          : 'application/${extension == 'pdf' ? 'pdf' : extension}';
      final meta = 'CHAT_FILE_V1|name:${Uri.encodeComponent(picked.name)}'
          '|storage:${Uri.encodeComponent(objectPath)}'
          '|bucket:${Uri.encodeComponent(storageBucket)}'
          '|e2ee:1'
          '|mime:${Uri.encodeComponent(mimeType)}|size:${bytes.length}';
      _dispatchInstantEncryptedMessage(
        text: picked.name,
        mediaType: mediaType,
        mediaMeta: meta,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fayl yuborilmadi: $error')),
      );
    }
  }

  Future<File?> _downloadChatFile(Map<String, String> meta) async {
    final storagePath = meta['storage'] ?? '';
    if (storagePath.isEmpty) return null;
    final bucket = (meta['bucket'] ?? '').isNotEmpty
        ? meta['bucket']!
        : 'chat_media';
    Uint8List rawBytes;
    try {
      rawBytes = await Supabase.instance.client.storage
          .from(bucket)
          .download(storagePath);
    } catch (_) {
      final altBucket =
          bucket == 'chat_media' ? 'advocate_licenses' : 'chat_media';
      rawBytes = await Supabase.instance.client.storage
          .from(altBucket)
          .download(storagePath);
    }
    // Decrypt E2EE chat file bytes if encrypted (`e2ee:1`), while leaving unencrypted #ariza files untouched
    final isPlainAriza = meta['e2ee'] == '0';
    final plainBytes = isPlainAriza
        ? rawBytes
        : await _YanE2eeCryptoEngine.decryptBytesAsync(rawBytes, _roomKey);
    final directory = await getTemporaryDirectory();
    final name = (meta['name'] ?? 'fayl')
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File('${directory.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(plainBytes, flush: true);
    return file;
  }

  Future<void> _openChatFile(Map<String, String> meta) async {
    try {
      final file = await _downloadChatFile(meta);
      if (file != null) await OpenFilex.open(file.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Faylni ochib bo‘lmadi: $error')),
        );
      }
    }
  }

  Future<void> _shareChatFile(Map<String, String> meta) async {
    try {
      final file = await _downloadChatFile(meta);
      if (file != null) {
        await Share.shareXFiles(<XFile>[XFile(file.path)], text: meta['name']);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Faylni ulashib bo‘lmadi: $error')),
        );
      }
    }
  }

  Future<void> _openReadyArizaFileDeliveryModal({String? initialCaption}) async {
    if (!mounted) return;

    File? selectedFile;
    String selectedFileName = '';
    final captionController = TextEditingController(
      text: initialCaption ??
          '#ariza Rasmiy tayyorlangan ariza hujjati. "Ko‘rish" tugmasi orqali tekshirib, "Qabul qilish" yoki "Rad etish" tugmasini bosing.',
    );
    bool isUploading = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> pickFromGalleryOrMedia({required bool isCamera}) async {
              try {
                if (isCamera) {
                  final camPerm = await Permission.camera.request();
                  if (!camPerm.isGranted) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Kameradan foydalanish uchun ilova ruxsatlarini yoqing.',
                          ),
                          backgroundColor: YanColors.destructiveRed,
                        ),
                      );
                    }
                    return;
                  }
                }
                final XFile? picked = isCamera
                    ? await _filePicker.pickImage(
                        source: ImageSource.camera,
                        imageQuality: 88,
                      )
                    : (await _filePicker.pickMedia() ??
                          await _filePicker.pickImage(
                            source: ImageSource.gallery,
                            imageQuality: 88,
                          ));
                if (picked != null) {
                  setSheetState(() {
                    selectedFile = File(picked.path);
                    selectedFileName = picked.name.isNotEmpty
                        ? picked.name
                        : picked.path.split(Platform.pathSeparator).last;
                  });
                }
              } catch (error) {
                debugPrint('Camera/Gallery pick error: $error');
              }
            }

            Future<void> pickFromDeviceStorage() async {
              try {
                final picked = await _pickAnyDeviceFile();
                if (picked == null) return;
                final file = await _materializePickedFile(picked);
                if (file == null) return;
                setSheetState(() {
                  selectedFile = file;
                  selectedFileName = picked.name;
                });
              } catch (error) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Fayl tanlanmadi: $error')),
                  );
                }
              }
            }

            Future<void> uploadAndSendArizaFile() async {
              if (selectedFile == null || selectedFileName.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Iltimos, avval xotira yoki galereyadan tayyor ariza faylini tanlang!',
                    ),
                    backgroundColor: YanColors.destructiveRed,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
                return;
              }

              setSheetState(() => isUploading = true);
              final now = DateTime.now();
              final nowIso = now.toUtc().toIso8601String();
              final arizaId = 'ARZ-${now.millisecondsSinceEpoch}';
              var storagePath = '';
              var storageBucket = 'advocate_licenses';

              // 1. Save the ORIGINAL unencrypted ariza file in Supabase Storage
              // so the firm can audit how arizas were written by advocates, AND
              // generate + upload a WATERMARKED copy for the client to inspect before confirming!
              final bytes = await selectedFile!.readAsBytes();
              final cleanName = selectedFileName.replaceAll(
                RegExp(r'[^a-zA-Z0-9._-]'),
                '_',
              );
              storagePath = 'provided_arizas/$arizaId/$cleanName';
              final watermarkedBytes = _buildWatermarkedArizaFileBytes(
                originalBytes: Uint8List.fromList(bytes),
                fileName: selectedFileName,
                arizaId: arizaId,
                advocateName: widget.profile.displayName,
              );
              final watermarkedStoragePath =
                  'provided_arizas/$arizaId/WATERMARKED_$cleanName';

              try {
                await Supabase.instance.client.storage
                    .from(storageBucket)
                    .uploadBinary(
                      storagePath,
                      Uint8List.fromList(bytes),
                      fileOptions: const FileOptions(upsert: true),
                    );
                await Supabase.instance.client.storage
                    .from(storageBucket)
                    .uploadBinary(
                      watermarkedStoragePath,
                      watermarkedBytes,
                      fileOptions: const FileOptions(upsert: true),
                    );
              } catch (_) {
                storageBucket = 'chat_media';
                try {
                  await Supabase.instance.client.storage
                      .from(storageBucket)
                      .uploadBinary(
                        storagePath,
                        Uint8List.fromList(bytes),
                        fileOptions: const FileOptions(upsert: true),
                      );
                  await Supabase.instance.client.storage
                      .from(storageBucket)
                      .uploadBinary(
                        watermarkedStoragePath,
                        watermarkedBytes,
                        fileOptions: const FileOptions(upsert: true),
                      );
                } catch (error) {
                  if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Ariza fayli yuklanmadi: $error')),
                    );
                  }
                  return;
                }
              }

              // 2. Save the 5-column record in Supabase `public.arizas`:
              // ariza_id, advocate_id, client_id, sent_time, status (null initially)
              final isAdvocateSender =
                  widget.profile.roleType == UserRole.advokat ||
                  widget.profile.roleType == UserRole.yordamchi;
              final advocateId = isAdvocateSender ? _myUserId : _peerUserId;
              final clientId = isAdvocateSender ? _peerUserId : _myUserId;

              await _upsertArizaRecordInSupabase(
                arizaId: arizaId,
                advocateId: advocateId,
                clientId: clientId,
                sentTimeIso: nowIso,
                status: null,
              );

              final metaObj = _ArizaFileDeliveryMeta(
                arizaId: arizaId,
                status: 'null',
                fileName: selectedFileName,
                storagePath: storagePath,
                watermarkedStoragePath: watermarkedStoragePath,
                storageBucket: storageBucket,
                localPath: selectedFile!.path,
                sentTimeIso: nowIso,
                ratedStars: 0,
              );

              // 3. Mark the ArizaOrderItem as sent by advocate (starts the 30-min client response window)
              YanRoleDataCatalog.markArizaSentByAdvocate(
                clientId: clientId,
                advocateId: advocateId,
                sentAt: now,
                attachmentMeta: metaObj.encode(),
              );
              await _YanE2eeCryptoEngine.persistArizaOrdersLedger();

              final noteText = captionController.text.trim().isEmpty
                  ? '#ariza Tayyor rasmiy ariza ($selectedFileName)'
                  : captionController.text.trim();
              final finalText = noteText.toLowerCase().contains('#ariza')
                  ? noteText
                  : '#ariza $noteText';

              if (sheetCtx.mounted) {
                Navigator.pop(sheetCtx);
              }

              _dispatchInstantEncryptedMessage(
                text: '$finalText\n📄 Hujjat: $selectedFileName ($arizaId)',
                mediaType: _ChatMediaType.document,
                mediaMeta: metaObj.encode(),
              );
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: YanColors.border,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Row(
                        children: <Widget>[
                          Icon(
                            Icons.verified_rounded,
                            color: YanColors.primaryBlue,
                            size: 22,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Tayyor rasmiy arizani topshirish (#ariza)',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: YanColors.primaryNavy,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Asl ariza fayli sifat nazorati uchun tizimda saqlanadi. Mijoz arizani "Qabul qilish" tugmasi orqali tasdiqlamaguncha faqat YAN360 himoya belgili ko‘rik nusxasini ko‘ra oladi.',
                        style: TextStyle(
                          fontSize: 12.2,
                          color: YanColors.mutedText,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),

                      Row(
                        children: <Widget>[
                          Expanded(
                            child: GestureDetector(
                              onTap: () =>
                                  pickFromGalleryOrMedia(isCamera: false),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                  horizontal: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: YanColors.lightBlue,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: YanColors.border),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Icon(
                                      Icons.folder_open_rounded,
                                      color: YanColors.primaryBlue,
                                      size: 19,
                                    ),
                                    SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        'Galereya / Media',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: YanColors.primaryNavy,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GestureDetector(
                              onTap: () =>
                                  pickFromGalleryOrMedia(isCamera: true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                  horizontal: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: YanColors.lightBlue,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: YanColors.border),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Icon(
                                      Icons.camera_alt_rounded,
                                      color: YanColors.primaryNavy,
                                      size: 19,
                                    ),
                                    SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        'Kamera (Skaner)',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: YanColors.primaryNavy,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: pickFromDeviceStorage,
                          icon: const Icon(Icons.folder_open_rounded),
                          label: const Text('Ichki xotiradan istalgan faylni tanlash'),
                        ),
                      ),

                      if (selectedFile != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: YanColors.successGreen.withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: YanColors.successGreen.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              const Icon(
                                Icons.insert_drive_file_rounded,
                                color: Color(0xFF0A936B),
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Tanlangan fayl: $selectedFileName',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.8,
                                    fontWeight: FontWeight.w800,
                                    color: YanColors.primaryNavy,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),

                      TextField(
                        controller: captionController,
                        maxLines: 2,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: YanColors.primaryNavy,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Mijoz uchun izoh (#ariza)',
                          filled: true,
                          fillColor: YanColors.lightBlue,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          onPressed: isUploading
                              ? null
                              : uploadAndSendArizaFile,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: YanColors.primaryBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: isUploading
                              ? const CupertinoActivityIndicator(
                                  color: Colors.white,
                                )
                              : const Icon(Icons.send_rounded, size: 18),
                          label: Text(
                            isUploading
                                ? 'Saqlanmoqda...'
                                : '#ariza FAYLINI MIJOZGA YUBORISH',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Generates a real watermarked copy of the advocate's `#ariza` file so the client
  /// can open and inspect it with watermarks BEFORE confirming (`Qabul qilish`).
  /// Once confirmed, the original unwatermarked file is sent!
  /// Builds a true diagonal background watermark for `.docx` (Word VML `<v:textpath>` background
  /// header watermark) and `.pdf` (incremental diagonal rotated PDF page content stream overlay)
  /// without inserting inline warning lines between paragraphs!
  Uint8List _buildWatermarkedArizaFileBytes({
    required Uint8List originalBytes,
    required String fileName,
    required String arizaId,
    required String advocateName,
  }) {
    final lower = fileName.toLowerCase();

    // 1. TRUE DIAGONAL BACKGROUND WATERMARK FOR WORD (.DOCX)
    if (lower.endsWith('.docx')) {
      try {
        final archive = ZipDecoder().decodeBytes(originalBytes);
        final outArchive = Archive();

        // Standard WordprocessingML diagonal VML background watermark header XML
        const watermarkHeaderXml =
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
            'xmlns:v="urn:schemas-microsoft-com:vml" '
            'xmlns:o="urn:schemas-microsoft-com:office:office">'
            '<w:p>'
            '<w:pPr><w:pStyle w:val="Header"/></w:pPr>'
            '<w:r>'
            '<w:rPr><w:noProof/></w:rPr>'
            '<w:pict>'
            '<v:shapetype id="_x0000_t136" coordsize="21600,21600" o:spt="136" adj="10800" path="m@7,l@8,m@5,21600l@6,21600e">'
            '<v:formulas>'
            '<v:f eqn="sum #0 0 10800"/>'
            '<v:f eqn="prod #0 2 1"/>'
            '<v:f eqn="sum 21600 0 @1"/>'
            '<v:f eqn="sum 0 0 @2"/>'
            '<v:f eqn="sum 21600 0 @3"/>'
            '<v:f eqn="if @0 @3 0"/>'
            '<v:f eqn="if @0 21600 @1"/>'
            '<v:f eqn="if @0 0 @2"/>'
            '<v:f eqn="if @0 @4 21600"/>'
            '<v:f eqn="mid @5 @6"/>'
            '<v:f eqn="mid @8 @5"/>'
            '<v:f eqn="mid @7 @8"/>'
            '<v:f eqn="mid @6 @7"/>'
            '<v:f eqn="sum @6 0 @5"/>'
            '</v:formulas>'
            '<v:path textpathok="t" o:connecttype="custom" o:connectlocs="@9,0;@10,10800;@11,21600;@12,10800" o:connectangles="270,180,90,0"/>'
            '<v:textpath on="t" fitshape="t"/>'
            '<v:handles><v:h position="#0,bottomRight" xrange="6629,14971"/></v:handles>'
            '<o:lock v:ext="edit" text="t" shapetype="t"/>'
            '</v:shapetype>'
            '<v:shape id="PowerPlusWaterMarkObject" o:spid="_x0000_s2049" type="#_x0000_t136" '
            'style="position:absolute;margin-left:0;margin-top:0;width:468pt;height:136pt;rotation:315;'
            'z-index:-251654144;mso-position-horizontal:center;mso-position-horizontal-relative:margin;'
            'mso-position-vertical:center;mso-position-vertical-relative:margin" '
            'o:allowincell="f" fillcolor="#B0BEC5" stroked="f">'
            '<v:fill opacity=".32"/>'
            '<v:textpath style="font-family:&quot;Arial&quot;;font-size:1pt" string="YAN360 • KO‘RIK NUSXASI"/>'
            '</v:shape>'
            '</w:pict>'
            '</w:r>'
            '</w:p>'
            '</w:hdr>';

        // Also inject a floating behind-text diagonal VML watermark shape once at the start of <w:body>
        // so mobile DOCX viewers that ignore <w:hdr> still render a diagonal background watermark behind the text!
        const bodyFloatingWatermarkParagraph =
            '<w:p xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">'
            '<w:pPr><w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/></w:pPr>'
            '<w:r>'
            '<w:rPr><w:noProof/></w:rPr>'
            '<w:pict>'
            '<v:shapetype id="_x0000_t136" coordsize="21600,21600" o:spt="136" adj="10800" path="m@7,l@8,m@5,21600l@6,21600e">'
            '<v:path textpathok="t" o:connecttype="custom"/>'
            '<v:textpath on="t" fitshape="t"/>'
            '</v:shapetype>'
            '<v:shape id="YanBodyWatermark1" type="#_x0000_t136" '
            'style="position:absolute;margin-left:18pt;margin-top:180pt;width:440pt;height:120pt;rotation:315;'
            'z-index:-251654144;mso-position-horizontal:center;mso-position-horizontal-relative:page;'
            'mso-position-vertical:center;mso-position-vertical-relative:page" '
            'o:allowincell="f" fillcolor="#90A4AE" stroked="f">'
            '<v:fill opacity=".28"/>'
            '<v:textpath style="font-family:&quot;Arial&quot;;font-size:1pt" string="YAN360 • KO‘RIK NUSXASI"/>'
            '</v:shape>'
            '</w:pict>'
            '</w:r>'
            '</w:p>';

        const wmHeaderFileName = 'word/header_yan360_wm.xml';
        const wmRelId = 'rIdYan360Wm99';

        for (final file in archive) {
          if (!file.isFile) continue;
          final rawData = file.content as List<int>;

          if (file.name == 'word/document.xml') {
            var xml = utf8.decode(rawData, allowMalformed: true);
            final bodyOpenIdx = xml.indexOf('<w:body>');
            if (bodyOpenIdx >= 0) {
              final insertPos = bodyOpenIdx + '<w:body>'.length;
              xml =
                  xml.substring(0, insertPos) +
                  bodyFloatingWatermarkParagraph +
                  xml.substring(insertPos);
            }
            // Attach headerReference to <w:sectPr> if not already referencing our watermark header
            if (xml.contains('<w:sectPr')) {
              xml = xml.replaceAllMapped(
                RegExp(r'<w:sectPr([^>]*)>'),
                (m) =>
                    '<w:sectPr${m.group(1)}>'
                    '<w:headerReference w:type="default" r:id="$wmRelId"/>'
                    '<w:headerReference w:type="first" r:id="$wmRelId"/>'
                    '<w:headerReference w:type="even" r:id="$wmRelId"/>',
              );
            }
            final encoded = utf8.encode(xml);
            outArchive.addFile(
              ArchiveFile(file.name, encoded.length, encoded),
            );
          } else if (file.name == 'word/_rels/document.xml.rels') {
            var relsXml = utf8.decode(rawData, allowMalformed: true);
            if (!relsXml.contains(wmRelId)) {
              relsXml = relsXml.replaceFirst(
                '</Relationships>',
                '<Relationship Id="$wmRelId" '
                    'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" '
                    'Target="header_yan360_wm.xml"/></Relationships>',
              );
            }
            final encoded = utf8.encode(relsXml);
            outArchive.addFile(
              ArchiveFile(file.name, encoded.length, encoded),
            );
          } else if (file.name == '[Content_Types].xml') {
            var ctXml = utf8.decode(rawData, allowMalformed: true);
            if (!ctXml.contains('header_yan360_wm.xml')) {
              ctXml = ctXml.replaceFirst(
                '</Types>',
                '<Override PartName="/word/header_yan360_wm.xml" '
                    'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/></Types>',
              );
            }
            final encoded = utf8.encode(ctXml);
            outArchive.addFile(
              ArchiveFile(file.name, encoded.length, encoded),
            );
          } else {
            outArchive.addFile(
              ArchiveFile(file.name, rawData.length, rawData),
            );
          }
        }

        final hdrBytes = utf8.encode(watermarkHeaderXml);
        outArchive.addFile(
          ArchiveFile(wmHeaderFileName, hdrBytes.length, hdrBytes),
        );

        final zipped = ZipEncoder().encode(outArchive);
        if (zipped != null && zipped.isNotEmpty) {
          return Uint8List.fromList(zipped);
        }
      } catch (_) {}
    }

    // 2. TRUE DIAGONAL WATERMARK FOR PDF (.PDF) — WORKS EVEN ON COMPRESSED / FLATEDECODE PDFS
    if (lower.endsWith('.pdf')) {
      try {
        return _stampDiagonalPdfWatermark(originalBytes, arizaId);
      } catch (_) {}
    }

    // 3. For .txt files
    if (lower.endsWith('.txt')) {
      try {
        final text = utf8.decode(originalBytes, allowMalformed: true);
        final buf = StringBuffer()
          ..writeln('[ YAN360 • HIMOYA BELGISI • KO‘RIK NUSXASI ($arizaId) ]\n')
          ..writeln(text)
          ..writeln('\n[ YAN360 • HIMOYA BELGISI • KO‘RIK NUSXASI ($arizaId) ]');
        return Uint8List.fromList(utf8.encode(buf.toString()));
      } catch (_) {}
    }

    return originalBytes;
  }

  /// Injects a diagonal 45-degree rotated semi-transparent watermark stream into every page
  /// of a PDF file (including compressed FlateDecode PDFs) by adding a new PDF stream object
  /// and appending its reference to each `/Type /Page` `/Contents` entry + `/Resources /Font`.
  /// Injects a diagonal 45-degree rotated background watermark stream into every page
  /// of a PDF file (including compressed FlateDecode PDFs) BEFORE the page content stream
  /// so the watermark renders behind the text without covering it!
  Uint8List _stampDiagonalPdfWatermark(Uint8List pdfBytes, String arizaId) {
    final raw = latin1.decode(pdfBytes, allowInvalid: true);

    var maxObjNum = 100;
    for (final m in RegExp(r'(\d+)\s+0\s+obj').allMatches(raw)) {
      final n = int.tryParse(m.group(1) ?? '') ?? 0;
      if (n > maxObjNum) maxObjNum = n;
    }
    final fontObjNum = maxObjNum + 1;
    final streamObjNum = maxObjNum + 2;

    // Diagonal 45-degree rotated watermark graphics stream (3 centered diagonal lines across the page)
    final wmContent =
        'q\n'
        '0.82 0.85 0.89 rg\n'
        'BT\n'
        '/FWM1 28 Tf\n'
        '0.7071 0.7071 -0.7071 0.7071 95 140 Tm\n'
        '(YAN360  HIMOYA BELGISI  -  KORIK NUSXASI) Tj\n'
        'ET\n'
        'BT\n'
        '/FWM1 28 Tf\n'
        '0.7071 0.7071 -0.7071 0.7071 95 340 Tm\n'
        '(YAN360  HIMOYA BELGISI  -  $arizaId) Tj\n'
        'ET\n'
        'BT\n'
        '/FWM1 28 Tf\n'
        '0.7071 0.7071 -0.7071 0.7071 95 540 Tm\n'
        '(YAN360  HIMOYA BELGISI  -  KORIK NUSXASI) Tj\n'
        'ET\n'
        'Q\n';

    // Prepend `streamObjNum 0 R` to `/Contents` so the watermark is drawn BEHIND the page text!
    var patched = raw.replaceAllMapped(
      RegExp(r'/Contents\s+(\d+\s+0\s+R)'),
      (m) => '/Contents [$streamObjNum 0 R ${m.group(1)}]',
    );
    if (patched == raw) {
      patched = raw.replaceAllMapped(
        RegExp(r'/Contents\s*\[([^\]]*)\]'),
        (m) => '/Contents [$streamObjNum 0 R ${m.group(1)}]',
      );
    }

    if (patched.contains('/Font')) {
      patched = patched.replaceAllMapped(
        RegExp(r'/Font\s*<<'),
        (m) => '/Font << /FWM1 $fontObjNum 0 R ',
      );
    } else {
      patched = patched.replaceAllMapped(
        RegExp(r'/Resources\s*<<'),
        (m) => '/Resources << /Font << /FWM1 $fontObjNum 0 R >> ',
      );
    }

    final extraObjects =
        '\n$fontObjNum 0 obj\n'
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\n'
        'endobj\n'
        '$streamObjNum 0 obj\n'
        '<< /Length ${wmContent.length} >>\n'
        'stream\n'
        '$wmContent'
        'endstream\n'
        'endobj\n';

    final eofIdx = patched.lastIndexOf('%%EOF');
    if (eofIdx > 0) {
      patched =
          patched.substring(0, eofIdx) +
          extraObjects +
          '%%EOF\n';
    } else {
      patched = '$patched$extraObjects%%EOF\n';
    }

    return Uint8List.fromList(latin1.encode(patched));
  }

  /// Downloads either the WATERMARKED inspection copy (when `useWatermarkedCopy = true`)
  /// or the ORIGINAL unwatermarked file (when `useWatermarkedCopy = false`).
  Future<Uint8List?> _downloadArizaFileBytes(
    _ArizaFileDeliveryMeta meta, {
    required bool useWatermarkedCopy,
  }) async {
    final targetStoragePath =
        (useWatermarkedCopy && meta.watermarkedStoragePath.isNotEmpty)
        ? meta.watermarkedStoragePath
        : meta.storagePath;

    if (targetStoragePath.isNotEmpty) {
      try {
        return await Supabase.instance.client.storage
            .from(meta.storageBucket)
            .download(targetStoragePath);
      } catch (_) {
        final altBucket = meta.storageBucket == 'advocate_licenses'
            ? 'chat_media'
            : 'advocate_licenses';
        try {
          return await Supabase.instance.client.storage
              .from(altBucket)
              .download(targetStoragePath);
        } catch (_) {}
      }
    }

    // Fallback to original storagePath if watermarked path wasn't found
    if (useWatermarkedCopy && meta.storagePath.isNotEmpty) {
      try {
        final raw = await Supabase.instance.client.storage
            .from(meta.storageBucket)
            .download(meta.storagePath);
        return _buildWatermarkedArizaFileBytes(
          originalBytes: raw,
          fileName: meta.fileName,
          arizaId: meta.arizaId,
          advocateName: widget.lawyer.fullName,
        );
      } catch (_) {}
    }

    if (meta.localPath.isNotEmpty) {
      final f = File(meta.localPath);
      if (f.existsSync()) {
        final raw = await f.readAsBytes();
        return useWatermarkedCopy
            ? _buildWatermarkedArizaFileBytes(
                originalBytes: Uint8List.fromList(raw),
                fileName: meta.fileName,
                arizaId: meta.arizaId,
                advocateName: widget.lawyer.fullName,
              )
            : Uint8List.fromList(raw);
      }
    }
    return null;
  }

  /// Opens the `#ariza` file directly in the phone's viewer (`OpenFilex.open`):
  /// - Before client confirms (`!isAccepted`): downloads and opens the WATERMARKED file (`YAN360_WATERMARK_...`).
  /// - After client confirms (`isAccepted`): opens the ORIGINAL unwatermarked file!
  Future<void> _openArizaFileInPhoneViewer(
    _ArizaFileDeliveryMeta meta, {
    bool? forceWatermarked,
  }) async {
    try {
      final isAccepted = meta.isEffectivelyAccepted(DateTime.now());
      final useWatermarked = forceWatermarked ?? !isAccepted;
      final bytes = await _downloadArizaFileBytes(
        meta,
        useWatermarkedCopy: useWatermarked,
      );
      if (bytes == null) {
        throw StateError('Faylni serverdan olib bo‘lmadi');
      }
      final directory = await getTemporaryDirectory();
      final safeName = meta.fileName.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final filePrefix = useWatermarked ? 'YAN360_WATERMARK_' : 'ASL_';
      final viewFile = File(
        '${directory.path}${Platform.pathSeparator}$filePrefix$safeName',
      );
      await viewFile.writeAsBytes(bytes, flush: true);
      await OpenFilex.open(viewFile.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Faylni ochib bo‘lmadi: $error')),
        );
      }
    }
  }

  /// Resolves and saves the clean, unwatermarked ORIGINAL `#ariza` file to the phone's
  /// memory (`Downloads` / `ApplicationDocumentsDirectory`) — ONLY available
  /// AFTER the client has accepted the ariza!
  Future<File?> _saveAcceptedArizaToPhoneMemory(
    _ArizaFileDeliveryMeta meta,
  ) async {
    try {
      final bytes = await _downloadArizaFileBytes(
        meta,
        useWatermarkedCopy: false,
      );
      if (bytes == null) return null;

      final cleanName = meta.fileName.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );

      final docsDir = await getApplicationDocumentsDirectory();
      final targetFile = File(
        '${docsDir.path}${Platform.pathSeparator}$cleanName',
      );
      await targetFile.writeAsBytes(bytes, flush: true);

      try {
        final androidDl = Directory('/storage/emulated/0/Download');
        if (androidDl.existsSync()) {
          final dlFile = File(
            '${androidDl.path}${Platform.pathSeparator}$cleanName',
          );
          await dlFile.writeAsBytes(bytes, flush: true);
          return dlFile;
        }
      } catch (_) {}

      return targetFile;
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleSaveAcceptedArizaButton(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
  ) async {
    final savedFile = await _saveAcceptedArizaToPhoneMemory(meta);
    if (!mounted) return;
    if (savedFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Faylni telefonga saqlab bo‘lmadi.')),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Asl ariza telefon xotirasiga saqlandi: ${savedFile.path}',
        ),
        backgroundColor: YanColors.successGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Shares the accepted ORIGINAL `#ariza` file across all apps on the phone (Telegram,
  /// WhatsApp, Gmail, Drive, Files, etc.) via the native system chooser.
  Future<void> _handleShareAcceptedArizaButton(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
  ) async {
    final savedFile = await _saveAcceptedArizaToPhoneMemory(meta);
    if (savedFile == null || !savedFile.existsSync()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Faylni ulashish uchun yuklab bo‘lmadi.'),
          ),
        );
      }
      return;
    }
    try {
      await Share.shareXFiles(
        <XFile>[XFile(savedFile.path)],
        text: meta.fileName,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ulashish oynasi ochilmadi: $error')),
        );
      }
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Ulashish oynasi ochildi (${meta.fileName})',
        ),
        backgroundColor: YanColors.primaryNavy,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _acceptArizaDelivery(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
  ) async {
    if (widget.profile.role == UserRole.advokat ||
        YanRoleDataCatalog.isSameParticipant(msg.senderId, _myUserId)) {
      return;
    }
    if (meta.status == 'accepted' || meta.status == 'rejected') return;
    final acceptedMetaObj = meta.copyWith(status: 'accepted');
    final updatedMeta = acceptedMetaObj.encode();
    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx >= 0) {
      setState(() {
        _messages[idx] = _messages[idx].copyWith(mediaMeta: updatedMeta);
      });
    }

    await _updateArizaStatusInSupabase(
      arizaId: meta.arizaId,
      status: 'accepted',
    );

    final isAdvocateSender =
        widget.profile.roleType == UserRole.advokat ||
        widget.profile.roleType == UserRole.yordamchi;
    final clientId = isAdvocateSender ? _peerUserId : _myUserId;
    final advocateId = isAdvocateSender ? _myUserId : _peerUserId;
    final advocateName = isAdvocateSender
        ? widget.profile.displayName
        : widget.lawyer.fullName;

    YanRoleDataCatalog.markArizaCompletedByHashtag(
      clientId: clientId,
      advocateId: advocateId,
      advocateName: advocateName,
      arizaContent: '${msg.text}\nFayl: ${meta.fileName}',
      attachmentMeta: updatedMeta,
    );
    await _YanE2eeCryptoEngine.persistArizaOrdersLedger();

    _roomChannel?.sendBroadcastMessage(
      event: 'e2ee_ariza_decision',
      payload: <String, dynamic>{
        'message_id': msg.id,
        'media_meta': updatedMeta,
        'decision': 'accepted',
      },
    );

    // Automatically deliver the ORIGINAL unwatermarked file in chat once the client confirms!
    if (meta.storagePath.isNotEmpty) {
      final ext = meta.fileName.contains('.')
          ? meta.fileName.split('.').last.toLowerCase()
          : 'docx';
      final mimeType = 'application/${ext == 'pdf' ? 'pdf' : ext}';
      final originalChatFileMeta =
          'CHAT_FILE_V1|name:${Uri.encodeComponent(meta.fileName)}'
          '|storage:${Uri.encodeComponent(meta.storagePath)}'
          '|bucket:${Uri.encodeComponent(meta.storageBucket)}'
          '|e2ee:0'
          '|mime:${Uri.encodeComponent(mimeType)}|size:0';
      _dispatchInstantEncryptedMessage(
        text: '✅ ASL NUSXA (Toza nusxa): ${meta.fileName}',
        mediaType: _ChatMediaType.document,
        mediaMeta: originalChatFileMeta,
      );
    }

    await _saveLocalEncryptedCache();
    await _syncMyRoomStateToProfileEnvelope(isOnline: true);

    if (!mounted) return;
    _openFiveEmptyStarsRatingSheet(msg, acceptedMetaObj);
  }

  Future<void> _promptMandatoryRejectionReasonDialog(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
  ) async {
    if (widget.profile.role == UserRole.advokat ||
        YanRoleDataCatalog.isSameParticipant(msg.senderId, _myUserId)) {
      return;
    }
    if (meta.status == 'accepted' || meta.status == 'rejected') return;
    final reasonController = TextEditingController();
    String? validationError;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: YanColors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Row(
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    color: YanColors.destructiveRed,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Arizani rad etish sababi (Majburiy)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Arizada qanday xatolik yoki kamchilik borligini yozing. Izoh kiritmasdan rad etib bo‘lmaydi.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: YanColors.mutedText,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonController,
                    maxLines: 3,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: YanColors.primaryNavy,
                    ),
                    decoration: InputDecoration(
                      hintText:
                          'Masalan: F.I.Sh. yoki sana noto‘g‘ri yozilgan, qo‘shimcha talab qolib ketgan...',
                      filled: true,
                      fillColor: YanColors.lightBlue,
                      errorText: validationError,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text(
                    'Bekor qilish',
                    style: TextStyle(
                      color: YanColors.mutedText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: YanColors.destructiveRed,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    final reason = reasonController.text.trim();
                    if (reason.length < 4) {
                      setDialogState(() {
                        validationError =
                            'Iltimos, xatolik haqida izoh yozing (majburiy)!';
                      });
                      return;
                    }
                    Navigator.pop(dialogCtx);
                    _submitArizaRejection(msg, meta, reason);
                  },
                  child: const Text(
                    'Rad etish va izohni yuborish',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _submitArizaRejection(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
    String mandatoryReason,
  ) async {
    final updatedMeta = meta
        .copyWith(status: 'rejected', rejectionReason: mandatoryReason)
        .encode();
    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx >= 0) {
      setState(() {
        _messages[idx] = _messages[idx].copyWith(mediaMeta: updatedMeta);
      });
    }

    await _updateArizaStatusInSupabase(
      arizaId: meta.arizaId,
      status: 'rejected',
    );

    final isAdvocateSender =
        widget.profile.roleType == UserRole.advokat ||
        widget.profile.roleType == UserRole.yordamchi;
    final clientId = isAdvocateSender ? _peerUserId : _myUserId;
    final advocateId = isAdvocateSender ? _myUserId : _peerUserId;

    YanRoleDataCatalog.markArizaRejectedByClient(
      clientId: clientId,
      advocateId: advocateId,
      rejectionReason: mandatoryReason,
    );
    await _YanE2eeCryptoEngine.persistArizaOrdersLedger();

    _roomChannel?.sendBroadcastMessage(
      event: 'e2ee_ariza_decision',
      payload: <String, dynamic>{
        'message_id': msg.id,
        'media_meta': updatedMeta,
        'decision': 'rejected',
        'rejection_reason': mandatoryReason,
      },
    );

    // Save state without sending any automatic follow-up message!
    // The original #ariza card stays red with the rejection reason until the advocate sends a new one.
    await _saveLocalEncryptedCache();
    await _syncMyRoomStateToProfileEnvelope(isOnline: true);
  }

  Future<void> _openFiveEmptyStarsRatingSheet(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta, {
    int initialStars = 0,
  }) async {
    if (widget.profile.role == UserRole.advokat ||
        YanRoleDataCatalog.isSameParticipant(msg.senderId, _myUserId)) {
      return;
    }
    if (meta.ratedStars > 0) return;
    var selectedStars = initialStars;

    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: YanColors.border,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: YanColors.successGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'ARIZA QABUL QILINDI • ADVOKATNI BAHOLASH',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0A936B),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${widget.lawyer.fullName} ishini baholang',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Sizning bahoyingiz advokatning umumiy reytingiga bevosita ta’sir qiladi.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.8,
                        color: YanColors.mutedText,
                      ),
                    ),
                    const SizedBox(height: 18),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List<Widget>.generate(5, (index) {
                        final starNum = index + 1;
                        final filled = starNum <= selectedStars;
                        return GestureDetector(
                          onTap: () =>
                              setSheetState(() => selectedStars = starNum),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(
                              filled
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 44,
                              color: filled
                                  ? const Color(0xFFF59E0B)
                                  : YanColors.primaryBlue,
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      selectedStars == 0
                          ? 'Yulduzchalardan birini tanlang (1 dan 5 gacha)'
                          : 'Tanlangan baho: $selectedStars / 5 yulduz',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: selectedStars == 0
                            ? YanColors.mutedText
                            : const Color(0xFFD97706),
                      ),
                    ),
                    const SizedBox(height: 18),

                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: selectedStars == 0
                            ? null
                            : () {
                                Navigator.pop(sheetCtx);
                                _submitClientStarRating(
                                  msg,
                                  meta,
                                  selectedStars,
                                );
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: YanColors.primaryBlue,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: const Text(
                          'BAHOLASHNI TASDIQLASH',
                          style: TextStyle(
                            fontSize: 13.8,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _submitClientStarRating(
    _ChatMessageItem msg,
    _ArizaFileDeliveryMeta meta,
    int stars,
  ) async {
    if (meta.ratedStars > 0 || stars < 1 || stars > 5) return;
    final updatedMeta = meta
        .copyWith(status: 'accepted', ratedStars: stars)
        .encode();
    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx >= 0) {
      setState(() {
        _messages[idx] = _messages[idx].copyWith(mediaMeta: updatedMeta);
      });
    }

    final newOverallRating = YanRoleDataCatalog.applyAdvocateStarRating(
      advocateId: _peerUserId,
      advocateName: widget.lawyer.fullName,
      stars: stars,
      clientName: widget.profile.displayName,
      ratingId: meta.arizaId,
    );

    _roomChannel?.sendBroadcastMessage(
      event: 'e2ee_ariza_decision',
      payload: <String, dynamic>{
        'message_id': msg.id,
        'media_meta': updatedMeta,
        'decision': 'rated',
        'rated_stars': stars,
        'ariza_id': meta.arizaId,
        'advocate_id': _peerUserId,
        'advocate_name': widget.lawyer.fullName,
        'client_name': widget.profile.displayName,
      },
    );

    await _saveLocalEncryptedCache();
    await _syncMyRoomStateToProfileEnvelope(
      isOnline: true,
      newAdvocateRatingEntry: <String, dynamic>{
        'advocate_id': _peerUserId,
        'advocate_name': widget.lawyer.fullName,
        'stars': stars,
        'ariza_id': meta.arizaId,
        'client_name': widget.profile.displayName,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      },
    );

    final starIcons = List<String>.filled(stars, '★').join() +
        List<String>.filled(5 - stars, '☆').join();
    _dispatchInstantEncryptedMessage(
      text:
          '⭐ ARIZA QABUL QILINDI VA BAHOLANDI: $starIcons ($stars/5)\n'
          '• Advokatning yangi umumiy reytingi: ${newOverallRating.toStringAsFixed(2)} ★',
      mediaType: _ChatMediaType.text,
    );
  }

  Future<void> _openPeerProfileAndDocumentsSheet() async {
    final amIAdvocate = widget.profile.roleType == UserRole.advokat;
    final peerIsAdvocate = !amIAdvocate;

    String peerFullName = widget.lawyer.fullName;
    String peerAvatarB64 = widget.lawyer.avatarBase64;
    String peerBirthDate = widget.lawyer.birthDate.trim();
    String peerSpec = widget.lawyer.specialization.trim();
    String peerLicense = widget.lawyer.licenseNumber.trim();
    int peerExpYears = widget.lawyer.experienceYears;
    String peerBio = widget.lawyer.bio.trim();

    // Collect all documents/files/arizas exchanged in this chat (both sides)
    final sharedDocs = <Map<String, dynamic>>[];
    for (final m in _messages) {
      final isMine = YanRoleDataCatalog.isSameParticipant(m.senderId, _myUserId);
      final arizaMeta = _ArizaFileDeliveryMeta.tryParse(m.mediaMeta, m.text);
      if (arizaMeta != null) {
        sharedDocs.add(<String, dynamic>{
          'kind': 'ariza',
          'name': arizaMeta.fileName.isNotEmpty
              ? arizaMeta.fileName
              : 'Rasmiy ariza hujjati',
          'typeLabel': 'Ariza',
          'isMine': isMine,
          'senderLabel': isMine ? 'Siz yuborgansiz' : '$peerFullName yuborgan',
          'sentAt': m.sentAt,
          'arizaMeta': arizaMeta,
        });
        continue;
      }
      final fileMeta = _parseChatFileMeta(m.mediaMeta);
      if (fileMeta != null &&
          (m.mediaType == _ChatMediaType.document ||
              m.mediaType == _ChatMediaType.image ||
              m.mediaType == _ChatMediaType.video)) {
        final rawName = (fileMeta['name'] ?? 'Hujjat').trim();
        final lower = rawName.toLowerCase();
        String typeLabel = 'Hujjat';
        if (lower.endsWith('.pdf')) {
          typeLabel = 'PDF';
        } else if (lower.endsWith('.docx') || lower.endsWith('.doc')) {
          typeLabel = 'DOCX';
        } else if (m.mediaType == _ChatMediaType.image ||
            lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png')) {
          typeLabel = 'Rasm';
        } else if (m.mediaType == _ChatMediaType.video) {
          typeLabel = 'Video';
        }
        sharedDocs.add(<String, dynamic>{
          'kind': 'chat_file',
          'name': rawName,
          'typeLabel': typeLabel,
          'isMine': isMine,
          'senderLabel': isMine ? 'Siz yuborgansiz' : '$peerFullName yuborgan',
          'sentAt': m.sentAt,
          'fileMeta': fileMeta,
        });
      }
    }
    sharedDocs.sort(
      (a, b) => (b['sentAt'] as DateTime).compareTo(a['sentAt'] as DateTime),
    );

    String fmtExactDate(DateTime dt) {
      final l = dt.toLocal();
      final dd = l.day.toString().padLeft(2, '0');
      final mm = l.month.toString().padLeft(2, '0');
      final hh = l.hour.toString().padLeft(2, '0');
      final mi = l.minute.toString().padLeft(2, '0');
      return '$dd.$mm.${l.year} • $hh:$mi';
    }

    // Live-fetch latest non-private profile fields (including birth_date) from Supabase
    Future<Map<String, dynamic>> fetchPeerPublicInfo() async {
      try {
        final row = await Supabase.instance.client
            .from('profiles')
            .select('full_name, public_key, role')
            .eq('id', _peerUserId)
            .maybeSingle();
        if (row != null) {
          final dbName = (row['full_name']?.toString() ?? '').trim();
          if (dbName.isNotEmpty) peerFullName = dbName;
          final pubKey = row['public_key']?.toString();
          if (pubKey != null &&
              pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
            final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);
            final advMeta = env['advocate_profile'] is Map
                ? Map<String, dynamic>.from(env['advocate_profile'] as Map)
                : const <String, dynamic>{};
            final bd = (advMeta['birth_date']?.toString() ?? '').trim();
            final topBd = (env['birth_date']?.toString() ?? '').trim();
            if (bd.isNotEmpty) {
              peerBirthDate = bd;
            } else if (topBd.isNotEmpty) {
              peerBirthDate = topBd;
            }
            final av = (advMeta['avatar_base64']?.toString() ?? '').trim();
            if (av.isNotEmpty) peerAvatarB64 = av;
            if (peerIsAdvocate) {
              final sp = (advMeta['specialization']?.toString() ?? '').trim();
              if (sp.isNotEmpty) peerSpec = sp;
              final lic = (advMeta['license_number']?.toString() ?? '').trim();
              if (lic.isNotEmpty) peerLicense = lic;
              final bio = (advMeta['bio']?.toString() ?? '').trim();
              if (bio.isNotEmpty) peerBio = bio;
              final expRaw = advMeta['experience_years'];
              if (expRaw is num && expRaw.toInt() > 0) {
                peerExpYears = expRaw.toInt();
              }
            }
          }
        }
      } catch (_) {}
      return <String, dynamic>{
        'name': peerFullName,
        'avatar': peerAvatarB64,
        'birthDate': peerBirthDate,
        'spec': peerSpec,
        'license': peerLicense,
        'exp': peerExpYears,
        'bio': peerBio,
      };
    }

    final futureInfo = fetchPeerPublicInfo();
    String selectedFilter = 'all'; // 'all' | 'mine' | 'peer'

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final filteredDocs = sharedDocs.where((d) {
              if (selectedFilter == 'mine') return d['isMine'] == true;
              if (selectedFilter == 'peer') return d['isMine'] == false;
              return true;
            }).toList(growable: false);

            return FutureBuilder<Map<String, dynamic>>(
              future: futureInfo,
              builder: (context, snap) {
                final info = snap.data;
                final displayName = (info?['name'] as String?) ?? peerFullName;
                final avatarB64 = (info?['avatar'] as String?) ?? peerAvatarB64;
                final birthDate = (info?['birthDate'] as String?) ?? peerBirthDate;
                final spec = (info?['spec'] as String?) ?? peerSpec;
                final license = (info?['license'] as String?) ?? peerLicense;
                final expYears = (info?['exp'] as int?) ?? peerExpYears;
                final bio = (info?['bio'] as String?) ?? peerBio;

                return Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.88,
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const SizedBox(height: 10),
                        Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFCBD5E1),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  peerIsAdvocate
                                      ? 'Advokat profili va hujjatlar'
                                      : 'Mijoz profili va hujjatlar',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: YanColors.primaryNavy,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: () => Navigator.pop(sheetCtx),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: YanColors.mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Color(0xFFE8EFF7)),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                            children: <Widget>[
                              // Public Profile Summary (NO location, NO phone, NO passport/private data)
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF5F8FC),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: YanColors.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Row(
                                      children: <Widget>[
                                        _LawyerAvatarPortrait(
                                          initials: widget.lawyer.initials,
                                          avatarBase64: avatarB64,
                                          avatarUrl: widget.lawyer.avatarUrl,
                                          isOnline: _isPeerOnline && _isMyAppInForeground,
                                          size: 58,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              Row(
                                                children: <Widget>[
                                                  Flexible(
                                                    child: Text(
                                                      displayName,
                                                      style: const TextStyle(
                                                        fontSize: 17,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: YanColors
                                                            .primaryNavy,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 5),
                                                  const Icon(
                                                    Icons.verified_rounded,
                                                    size: 17,
                                                    color:
                                                        YanColors.primaryBlue,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 9,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFEAF3FC),
                                                  borderRadius:
                                                      BorderRadius.circular(999),
                                                ),
                                                child: Text(
                                                  peerIsAdvocate
                                                      ? 'Rasmiy advokat'
                                                      : 'Mijoz',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color:
                                                        YanColors.primaryBlue,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 14),
                                    const Divider(
                                      height: 1,
                                      color: Color(0xFFDCE6F2),
                                    ),
                                    const SizedBox(height: 12),
                                    _DetailInfoRow(
                                      label: 'Tug‘ilgan sana',
                                      value: birthDate.isEmpty
                                          ? 'Kiritilmagan'
                                          : birthDate,
                                    ),
                                    if (peerIsAdvocate && spec.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Mutaxassisligi',
                                        value: spec,
                                      ),
                                    if (peerIsAdvocate && expYears > 0)
                                      _DetailInfoRow(
                                        label: 'Ish tajribasi',
                                        value: '$expYears yil',
                                      ),
                                    if (peerIsAdvocate && license.isNotEmpty)
                                      _DetailInfoRow(
                                        label: 'Litsenziya raqami',
                                        value: license,
                                      ),
                                    if (peerIsAdvocate && bio.isNotEmpty) ...<Widget>[
                                      const SizedBox(height: 8),
                                      const Text(
                                        'Advokat haqida',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: YanColors.mutedText,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        bio,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: YanColors.primaryNavy,
                                          height: 1.45,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),

                              // Shared Documents Header + Filter Pills
                              Row(
                                children: <Widget>[
                                  const Icon(
                                    Icons.folder_copy_outlined,
                                    size: 18,
                                    color: YanColors.primaryBlue,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      'Yuborilgan hujjatlar (${sharedDocs.length})',
                                      style: const TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        color: YanColors.primaryNavy,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: <Widget>[
                                    for (final entry in const <(String, String)>[
                                      ('all', 'Barchasi'),
                                      ('mine', 'Men yuborgan'),
                                      ('peer', 'Suhbatdosh yuborgan'),
                                    ])
                                      Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: GestureDetector(
                                          onTap: () => setSheetState(
                                            () => selectedFilter = entry.$1,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 13,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: selectedFilter == entry.$1
                                                  ? YanColors.primaryBlue
                                                  : const Color(0xFFF5F8FC),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: selectedFilter == entry.$1
                                                    ? YanColors.primaryBlue
                                                    : YanColors.border,
                                              ),
                                            ),
                                            child: Text(
                                              entry.$2,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: selectedFilter == entry.$1
                                                    ? Colors.white
                                                    : YanColors.primaryNavy,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),

                              if (filteredDocs.isEmpty)
                                Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: YanColors.border),
                                  ),
                                  child: const Text(
                                    'Hozircha yuborilgan hujjatlar yo‘q.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: YanColors.mutedText,
                                    ),
                                  ),
                                )
                              else
                                ...filteredDocs.map((doc) {
                                  final sentAt = doc['sentAt'] as DateTime;
                                  final isAriza = doc['kind'] == 'ariza';
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 9),
                                    child: InkWell(
                                      onTap: () {
                                        Navigator.pop(sheetCtx);
                                        if (isAriza) {
                                          final am = doc['arizaMeta']
                                              as _ArizaFileDeliveryMeta;
                                          final accepted = am
                                              .isEffectivelyAccepted(DateTime.now());
                                          _openArizaFileInPhoneViewer(
                                            am,
                                            forceWatermarked: !accepted,
                                          );
                                        } else {
                                          _openChatFile(
                                            doc['fileMeta'] as Map<String, String>,
                                          );
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(15),
                                      child: Container(
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(15),
                                          border: Border.all(
                                            color: YanColors.border,
                                          ),
                                        ),
                                        child: Row(
                                          children: <Widget>[
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 6,
                                              ),
                                              decoration: BoxDecoration(
                                                color: isAriza
                                                    ? const Color(0xFFECFDF5)
                                                    : const Color(0xFFEAF3FC),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                doc['typeLabel'] as String,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: isAriza
                                                      ? const Color(0xFF059669)
                                                      : YanColors.primaryBlue,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 11),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: <Widget>[
                                                  Text(
                                                    doc['name'] as String,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          YanColors.primaryNavy,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    '${doc['senderLabel']} • ${fmtExactDate(sentAt)}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          YanColors.mutedText,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            const Icon(
                                              Icons.open_in_new_rounded,
                                              size: 17,
                                              color: YanColors.primaryBlue,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _openCallOptionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: YanColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  _LawyerAvatarPortrait(
                    initials: widget.lawyer.initials,
                avatarBase64: widget.lawyer.avatarBase64,
                avatarUrl: widget.lawyer.avatarUrl,
                    isOnline: _isPeerOnline,
                    size: 44,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.lawyer.fullName,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: YanColors.primaryNavy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _isPeerOnline
                              ? 'Onlayn • Himoyalangan qo‘ng‘iroq'
                              : 'Oflayn • Qo‘ng‘iroq bildirishnomasi yuboriladi',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _isPeerOnline
                                ? YanColors.successGreen
                                : YanColors.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () {
                  Navigator.pop(ctx);
                  _startE2eeCall(isVideo: false);
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: YanColors.lightBlue,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: YanColors.border),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 46,
                        height: 46,
                        decoration: const BoxDecoration(
                          color: YanColors.primaryBlue,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.call_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 13),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Audio qo‘ng‘iroq (Ovozli)',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: YanColors.primaryNavy,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Himoyalangan ovozli aloqa',
                              style: TextStyle(
                                fontSize: 12,
                                color: YanColors.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 16,
                        color: YanColors.primaryBlue,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () {
                  Navigator.pop(ctx);
                  _startE2eeCall(isVideo: true);
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: YanColors.lightBlue,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: YanColors.border),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 46,
                        height: 46,
                        decoration: const BoxDecoration(
                          color: YanColors.primaryNavy,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.videocam_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 13),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Video qo‘ng‘iroq (HD Video)',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: YanColors.primaryNavy,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Yuzma-yuz video maslahat',
                              style: TextStyle(
                                fontSize: 12,
                                color: YanColors.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 16,
                        color: YanColors.primaryNavy,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startE2eeCall({
    required bool isVideo,
    bool isAnswering = false,
    String? existingCallId,
    String? consultationId,
    DateTime? consultationDeadlineAt,
  }) async {
    final callId = existingCallId ??
        'CALL-${DateTime.now().millisecondsSinceEpoch}-${_myUserId.hashCode.abs()}';

    if (consultationId != null) {
      ConsultationRepository.instance.markStatus(consultationId, 'in_progress');
    }

    if (!mounted) return;
    final outcome = await Navigator.of(context).push<_TelegramCallOutcome>(
      MaterialPageRoute<_TelegramCallOutcome>(
        builder: (_) => _E2eeLiveCallScreen(
          callId: callId,
          peerId: _peerUserId,
          peerName: widget.lawyer.fullName,
          peerInitials: widget.lawyer.initials,
          peerSubtitle: consultationId != null
              ? 'Rasmiy 19 daqiqalik konsultatsiya'
              : widget.lawyer.specialization,
          myUserId: _myUserId,
          myUserName: widget.profile.displayName,
          roomKey: _roomKey,
          roomChannel: _roomChannel,
          isInitialVideo: isVideo,
          isCaller: !isAnswering,
          consultationId: consultationId,
          consultationDeadlineAt: consultationDeadlineAt,
        ),
      ),
    );

    if (outcome != null && mounted && !isAnswering) {
      final callMeta = _TelegramCallLogMeta(
        callId: callId,
        callType: outcome.wasVideo ? 'video' : 'audio',
        status: outcome.status,
        durationSeconds: outcome.durationSeconds,
        callerId: _myUserId,
      ).encode();

      _dispatchInstantEncryptedMessage(
        text: outcome.summaryTitle,
        mediaType: _ChatMediaType.callLog,
        mediaMeta: callMeta,
      );
    }

    // After a consultation call ends, automatically prompt the client with 5-star rating!
    final isClientRole =
        widget.profile.roleType == UserRole.oddiy ||
        widget.profile.roleType == UserRole.mijoz;
    if (consultationId != null && mounted && isClientRole) {
      await _showConsultationRatingDialog(
        consultationId: consultationId,
        advocateName: widget.lawyer.fullName,
      );
    }
  }

  Future<void> _showConsultationRatingDialog({
    required String consultationId,
    required String advocateName,
  }) async {
    var selectedStars = 5;
    final commentCtrl = TextEditingController();
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(26),
                side: const BorderSide(color: Color(0xFFDCEBFF)),
              ),
              title: const Row(
                children: <Widget>[
                  Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 26),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Konsultatsiyani baholang',
                      style: TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0B1F3A),
                      ),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '$advocateName bilan o‘tkazilgan video konsultatsiya sifatini 1 dan 5 gacha yulduz bilan baholang:',
                    style: const TextStyle(
                      fontSize: 12.8,
                      color: Color(0xFF64748B),
                      height: 1.42,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List<Widget>.generate(5, (i) {
                      final starNum = i + 1;
                      final active = starNum <= selectedStars;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setDlgState(() => selectedStars = starNum);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(
                            active ? Icons.star_rounded : Icons.star_outline_rounded,
                            size: 38,
                            color: active
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFFCBD5E1),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: commentCtrl,
                    maxLines: 2,
                    style: const TextStyle(color: Color(0xFF0B1F3A), fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Qisqa izohingiz (ixtiyoriy)...',
                      hintStyle: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12.8,
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF0F7FF),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFDCEBFF)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFF1677FF)),
                      ),
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dlgCtx, false),
                  child: const Text(
                    'Keyinroq',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1677FF),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => Navigator.pop(dlgCtx, true),
                  child: const Text(
                    'Bahoni saqlash',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (submitted == true) {
      await ConsultationRepository.instance.submitConsultationRating(
        consultationId: consultationId,
        stars: selectedStars,
        comment: commentCtrl.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rahmat! Konsultatsiya $selectedStars yulduz bilan baholandi.'),
            backgroundColor: YanColors.successGreen,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
    commentCtrl.dispose();
  }

  Widget _buildConsultationBookingCard(_ChatMessageItem m, Map<String, dynamic> meta) {
    final now = DateTime.now();
    final cId = meta['id']?.toString() ?? '';
    final advName = meta['advocate_name']?.toString() ?? widget.lawyer.fullName;
    final clientName = meta['client_name']?.toString() ?? 'Mijoz';
    final dateKey = meta['date_key']?.toString() ?? '';
    final hour = (meta['hour'] as num?)?.toInt() ?? 0;
    final slot = (meta['slot'] as num?)?.toInt() ?? 0;
    final start = DateTime.tryParse(meta['start_iso']?.toString() ?? '')?.toLocal() ??
        ConsultationSlotMath.slotStartDateTime(dateKey, hour, slot);
    final end = DateTime.tryParse(meta['end_iso']?.toString() ?? '')?.toLocal() ??
        start.add(const Duration(minutes: 19));

    final repoBooking = ConsultationRepository.instance.consultations.value
        .where((c) => c.id == cId)
        .firstOrNull;
    final isLiveNow = !now.isBefore(start) && now.isBefore(end);
    final isBeforeStart = now.isBefore(start);
    final isAfterEnd = !now.isBefore(end);
    final ratedStars = repoBooking?.ratingStars ?? 0;
    final isClientRole =
        widget.profile.roleType == UserRole.oddiy ||
        widget.profile.roleType == UserRole.mijoz;

    final timeWindow = ConsultationSlotMath.formatSlotRange(hour, slot);
    final dateLabel = ConsultationSlotMath.formatFriendlyDate(
      ConsultationSlotMath.parseDateKey(dateKey),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFFFFFFFF), Color(0xFFF3F8FF)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isLiveNow
              ? const Color(0xFF10B981)
              : const Color(0xFFDCEBFF),
          width: isLiveNow ? 1.7 : 1.1,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFF1677FF).withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: isLiveNow
                      ? const Color(0xFFECFDF5)
                      : const Color(0xFFEBF4FF),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  isLiveNow
                      ? '● HOZIR FAOL • ${ConsultationSlotMath.formatCountdown(end.difference(now))}'
                      : isBeforeStart
                      ? 'KONSULTATSIYA BAND QILINDI'
                      : 'KONSULTATSIYA YAKUNLANDI',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: isLiveNow
                        ? const Color(0xFF059669)
                        : const Color(0xFF1677FF),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                cId,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '$dateLabel • $timeWindow',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0B1F3A),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Advokat: $advName • Mijoz: $clientName',
            style: const TextStyle(
              fontSize: 12.2,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F7FF),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: const Color(0xFFDCEBFF)),
            ),
            child: Text(
              '⏱ Video qo‘ng‘iroq faqat $timeWindow oralig‘ida (19 daq) faol bo‘ladi va taymer 00:00 ga yetganda har ikki tomon uchun avtomatik yakunlanadi.',
              style: const TextStyle(
                fontSize: 11.4,
                height: 1.4,
                color: Color(0xFF1E3A5F),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: isLiveNow
                  ? () => _startE2eeCall(
                        isVideo: true,
                        consultationId: cId,
                        consultationDeadlineAt: end,
                      )
                  : null,
              icon: Icon(
                isLiveNow
                    ? Icons.videocam_rounded
                    : isBeforeStart
                    ? Icons.lock_clock_rounded
                    : Icons.check_circle_outline_rounded,
                size: 18,
              ),
              label: Text(
                isLiveNow
                    ? 'Video qo‘ng‘iroqni boshlash (${ConsultationSlotMath.formatCountdown(end.difference(now))})'
                    : isBeforeStart
                    ? 'Boshlanishigacha: ${ConsultationSlotMath.formatCountdown(start.difference(now))}'
                    : 'Konsultatsiya muddati yakunlandi',
                style: const TextStyle(
                  fontSize: 12.6,
                  fontWeight: FontWeight.w900,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1677FF),
                disabledBackgroundColor: const Color(0xFFE2E8F0),
                foregroundColor: Colors.white,
                disabledForegroundColor: const Color(0xFF64748B),
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          if (isAfterEnd && isClientRole) ...<Widget>[
            const SizedBox(height: 8),
            if (ratedStars > 0)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(Icons.star_rounded, size: 17, color: Color(0xFFF59E0B)),
                  const SizedBox(width: 5),
                  Text(
                    'Sizning bahoingiz: $ratedStars / 5 yulduz',
                    style: const TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB45309),
                    ),
                  ),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _showConsultationRatingDialog(
                    consultationId: cId,
                    advocateName: advName,
                  ),
                  icon: const Icon(Icons.star_outline_rounded, size: 17, color: Color(0xFFF59E0B)),
                  label: const Text(
                    'Konsultatsiyani baholash (5 yulduz)',
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB45309),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFFFBEB),
                    side: const BorderSide(color: Color(0xFFFCD34D)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _openInChatContractInvitationSheet() async {
    final isAdvocate =
        widget.profile.roleType == UserRole.advokat ||
        widget.profile.roleType == UserRole.yordamchi;
    final ctrl = TextEditingController();

    final summary = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCEBFF),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.handshake_rounded,
                          color: Color(0xFF059669),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              isAdvocate
                                  ? 'Mijozga shartnoma taklifi yuborish'
                                  : 'Advokatga shartnoma taklifi yuborish',
                              style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0B1F3A),
                              ),
                            ),
                            Text(
                              widget.lawyer.fullName,
                              style: const TextStyle(
                                fontSize: 12.2,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1677FF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    isAdvocate
                        ? 'Mijozni shaxsiy mijozingiz sifatida biriktirish uchun qisqa rasmiy taklif matnini kiriting:'
                        : 'Nega bu advokatga tayanmoqchisiz? Aynan qaysi masalada murojaat qilayotganingizni bayon eta olasizmi?',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0B1F3A),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    maxLines: 4,
                    style: const TextStyle(
                      fontSize: 13.6,
                      color: Color(0xFF0B1F3A),
                    ),
                    decoration: InputDecoration(
                      hintText: isAdvocate
                          ? 'Masalan: Sizning huquqiy masalangiz bo‘yicha shaxsiy advokatingiz sifatida hamkorlik qilishni taklif qilaman.'
                          : 'Masalan: Oila/mulk masalasida huquqiy himoya kerak...',
                      hintStyle: const TextStyle(
                        fontSize: 12.4,
                        color: Color(0xFF94A3B8),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF0F7FF),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(color: Color(0xFFDCEBFF)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: Color(0xFF10B981),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        final txt = ctrl.text.trim();
                        if (txt.length < 5) {
                          ScaffoldMessenger.of(sheetCtx).showSnackBar(
                            const SnackBar(
                              content: Text('Iltimos, qisqa izoh kiriting.'),
                              backgroundColor: Color(0xFFE11D48),
                            ),
                          );
                          return;
                        }
                        Navigator.pop(sheetCtx, txt);
                      },
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text(
                        'Taklifni chatga yuborish',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
          ),
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 400), ctrl.dispose);

    if (summary == null || summary.isEmpty || !mounted) return;
    final inv = await ContractLinkRepository.instance.createInvitation(
      senderId: _myUserId,
      senderRole: isAdvocate ? 'advocate' : 'client',
      senderName: widget.profile.displayName,
      clientId: isAdvocate ? _peerUserId : _myUserId,
      clientName: isAdvocate ? widget.lawyer.fullName : widget.profile.displayName,
      advocateId: isAdvocate ? _myUserId : _peerUserId,
      advocateName: isAdvocate ? widget.profile.displayName : widget.lawyer.fullName,
      caseSummary: summary,
    );
    if (inv == null || !mounted) return;
    _dispatchInstantEncryptedMessage(
      text: '🤝 Rasmiy shartnoma taklifi (${inv.id})',
      mediaType: _ChatMediaType.document,
      mediaMeta: inv.encodeChatMeta(),
    );
  }

  Future<void> _handleRejectContractInvitation(ContractInvitation inv) async {
    final reasonCtrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFDCEBFF)),
        ),
        title: const Row(
          children: <Widget>[
            Icon(Icons.cancel_outlined, color: Color(0xFFE11D48), size: 24),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Taklifni rad etish sababi',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B1F3A),
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'Iltimos, shartnoma taklifini rad etish sababini yozib qoldiring (ikkinchi tomonga ko‘rinadi):',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              style: const TextStyle(fontSize: 13.5, color: Color(0xFF0B1F3A)),
              decoration: InputDecoration(
                hintText: 'Sababini yozing...',
                filled: true,
                fillColor: const Color(0xFFFFF1F2),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFFECDD3)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE11D48)),
                ),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Bekor qilish', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              final r = reasonCtrl.text.trim();
              if (r.length < 3) return;
              Navigator.pop(dlgCtx, r);
            },
            child: const Text('Rad etish', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), reasonCtrl.dispose);
    if (reason == null || reason.isEmpty) return;

    final err = await ContractLinkRepository.instance.rejectInvitation(
      inv: inv,
      reason: reason,
    );
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            err ?? 'Shartnoma taklifi rad etildi va sababi yuborildi.',
          ),
          backgroundColor: const Color(0xFFE11D48),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildContractInvitationCard(ContractInvitation embeddedInv) {
    return ValueListenableBuilder<List<ContractInvitation>>(
      valueListenable: ContractLinkRepository.instance.invitations,
      builder: (context, _, __) {
        final inv =
            ContractLinkRepository.instance.findInvitationById(embeddedInv.id) ??
            embeddedInv;
        final myAuthId = Supabase.instance.client.auth.currentUser?.id ?? '';
        // Match strictly by participant ID (never by role string) so the receiver
        // ALWAYS sees Qabul qilish / Rad etish and the sender NEVER sees them.
        final iAmSender =
            YanRoleDataCatalog.isSameParticipant(inv.senderId, _myUserId) ||
            (myAuthId.isNotEmpty &&
                YanRoleDataCatalog.isSameParticipant(inv.senderId, myAuthId));
        final canRespond = !iAmSender && inv.isPending;

        final statusColor = inv.isAccepted
            ? const Color(0xFF059669)
            : inv.isRejected
            ? const Color(0xFFE11D48)
            : const Color(0xFF1677FF);
        final statusBg = inv.isAccepted
            ? const Color(0xFFECFDF5)
            : inv.isRejected
            ? const Color(0xFFFFF1F2)
            : const Color(0xFFEFF6FF);
        final statusLabel = inv.isAccepted
            ? 'Tasdiqlandi'
            : inv.isRejected
            ? 'Rad etildi'
            : 'Shartnoma taklifi';
        final statusIcon = inv.isAccepted
            ? Icons.verified_rounded
            : inv.isRejected
            ? Icons.cancel_rounded
            : Icons.handshake_rounded;

        final cleanId = inv.id.trim();
        final shortRef = cleanId.length > 10
            ? '#${cleanId.substring(cleanId.length - 6)}'
            : '#$cleanId';

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: inv.isAccepted
                  ? const Color(0xFFA7F3D0)
                  : inv.isRejected
                  ? const Color(0xFFFECDD3)
                  : const Color(0xFFE2E8F0),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Header row: status pill + compact 1-tap copyable reference code
              Row(
                children: <Widget>[
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(statusIcon, size: 12.5, color: statusColor),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              statusLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Clipboard.setData(ClipboardData(text: cleanId));
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text('Shartnoma raqami nusxalandi: $cleanId'),
                            backgroundColor: const Color(0xFF0F172A),
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            shortRef,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.copy_rounded,
                            size: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),
              Text(
                inv.senderRole == 'advocate'
                    ? 'Advokat hamkorlik taklifi'
                    : 'Shartnoma so‘rovi',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 10),
              // Clean parties block (names only, no raw UUID clutter)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.gavel_rounded,
                          size: 13.5,
                          color: Color(0xFF64748B),
                        ),
                        const SizedBox(width: 7),
                        const Text(
                          'Advokat:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            inv.advocateName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.person_outline_rounded,
                          size: 14,
                          color: Color(0xFF64748B),
                        ),
                        const SizedBox(width: 7),
                        const Text(
                          'Mijoz:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            inv.clientName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1677FF),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (inv.caseSummary.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9).withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Masala',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        inv.caseSummary.trim(),
                        style: const TextStyle(
                          fontSize: 12.8,
                          height: 1.4,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (inv.isAccepted) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: <Widget>[
                      Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: Color(0xFF059669),
                      ),
                      SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'Shartnoma faol — audio va video qo‘ng‘iroqlar ochiq',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF059669),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (inv.isRejected) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF1F2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    inv.rejectionReason.trim().isEmpty
                        ? 'Taklif rad etildi'
                        : 'Sabab: ${inv.rejectionReason.trim()}',
                    style: const TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFE11D48),
                    ),
                  ),
                ),
              ] else if (canRespond) ...<Widget>[
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _handleRejectContractInvitation(inv),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFE11D48),
                          backgroundColor: const Color(0xFFFFF1F2),
                          side: const BorderSide(color: Color(0xFFFECDD3)),
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        child: const Text(
                          'Rad etish',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () async {
                          HapticFeedback.mediumImpact();
                          final err = await ContractLinkRepository.instance
                              .acceptInvitation(inv);
                          if (mounted) {
                            setState(() {});
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  err ??
                                      'Shartnoma tasdiqlandi! Endi qo‘ng‘iroqlar faol.',
                                ),
                                backgroundColor: err != null
                                    ? const Color(0xFFE11D48)
                                    : const Color(0xFF10B981),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        child: const Text(
                          'Qabul qilish',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ] else ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: <Widget>[
                      Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: Color(0xFF64748B),
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Javob kutilmoqda',
                          style: TextStyle(
                            fontSize: 11.6,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _showMessageDetailsSheet(_ChatMessageItem msg) {
    final mine = msg.isMine(_myUserId);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: YanColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Row(
                children: <Widget>[
                  Icon(
                    Icons.verified_user_rounded,
                    color: YanColors.primaryBlue,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Xabar tafsilotlari',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: YanColors.lightBlue,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: YanColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _DetailInfoRow(
                      label: 'Yuboruvchi',
                      value: mine ? 'Siz (${msg.senderName})' : msg.senderName,
                    ),
                    _DetailInfoRow(
                      label: 'Yuborilgan vaqti',
                      value: msg.formattedFullDateTime,
                    ),
                    _DetailInfoRow(
                      label: 'Xabar holati',
                      value: msg.isSeen
                          ? '✓✓ O‘qildi'
                          : '✓ Yuborildi • Hali o‘qilmagan',
                    ),
                    if (msg.isSeen && msg.formattedSeenDateTime != null)
                      _DetailInfoRow(
                        label: 'O‘qilgan vaqti',
                        value: msg.formattedSeenDateTime!,
                      ),
                    const Divider(height: 16, color: Color(0xFFDCE9F7)),
                    const Text(
                      'Himoyalangan xabar holati:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: YanColors.mutedText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      msg.encryptedCiphertext,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: YanColors.primaryNavy,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAttachmentSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Hujjat va fayl yuborish',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: YanColors.primaryNavy,
                ),
              ),
              const SizedBox(height: 14),
              _AttachmentOptionTile(
                icon: Icons.attach_file_rounded,
                title: 'Qurilmadan istalgan fayl yuborish',
                subtitle: 'Rasm, PDF, hujjat, audio, video va boshqa fayllar',
                onTap: () {
                  Navigator.pop(ctx);
                  _pickAndSendChatFile();
                },
              ),
              _AttachmentOptionTile(
                icon: Icons.verified_rounded,
                title: 'Tayyor rasmiy arizani topshirish (#ariza)',
                subtitle:
                    'Xotira yoki galereyadan fayl tanlash • Himoya belgisi va 5 yulduzli baholash bilan',
                onTap: () {
                  Navigator.pop(ctx);
                  _openReadyArizaFileDeliveryModal();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const List<String> _uzShortMonths = <String>[
    'yan',
    'fev',
    'mar',
    'apr',
    'may',
    'iyn',
    'iyl',
    'avg',
    'sen',
    'okt',
    'noy',
    'dek',
  ];

  String get _peerPresenceSubtitle {
    if (_isPeerOnline && _isMyAppInForeground) {
      return 'Onlayn';
    }
    final rawSeen = _peerLastSeen;
    if (rawSeen == null) {
      return 'Oflayn';
    }
    final seen = rawSeen.toLocal();
    final now = DateTime.now();
    final diff = now.difference(seen);

    if (!diff.isNegative && diff.inSeconds < 60) {
      return 'Hozirgina onlayn edi';
    }
    if (!diff.isNegative && diff.inMinutes < 60) {
      return '${diff.inMinutes} daq oldin';
    }

    final hh = seen.hour.toString().padLeft(2, '0');
    final mm = seen.minute.toString().padLeft(2, '0');
    final todayStart = DateTime(now.year, now.month, now.day);
    final seenDay = DateTime(seen.year, seen.month, seen.day);
    final dayDiff = todayStart.difference(seenDay).inDays;

    if (dayDiff == 0) {
      return 'Bugun, $hh:$mm';
    }
    if (dayDiff == 1) {
      return 'Kecha, $hh:$mm';
    }
    if (seen.year == now.year) {
      final monthLabel = _uzShortMonths[(seen.month - 1).clamp(0, 11)];
      return '${seen.day} $monthLabel, $hh:$mm';
    }
    final dd = seen.day.toString().padLeft(2, '0');
    final mo = seen.month.toString().padLeft(2, '0');
    return '$dd.$mo.${seen.year}';
  }

  /// Renders the `#ariza` card controls:
  /// - Before client accepts: ONLY `Ko‘rish` button (opens in-app YAN360 Watermarked preview)
  ///   + `Qabul qilish` and `Rad etish` buttons.
  /// - After client accepts: `Ko‘rish` + `Saqlash` (phone memory) + `Ulashish` (all apps)
  ///   + 5 Empty Stars (`☆ ☆ ☆ ☆ ☆`) rating!
  String _formatArizaResponseCountdown(DateTime sentAt, DateTime now) {
    final remaining = sentAt.add(const Duration(minutes: 30)).difference(now);
    if (remaining.isNegative) return 'muddati tugagan';
    final seconds = remaining.inSeconds;
    final minutesPart = (seconds ~/ 60).toString().padLeft(2, '0');
    final secondsPart = (seconds % 60).toString().padLeft(2, '0');
    return '$minutesPart:$secondsPart';
  }

  Widget _buildTelegramCallLogCard(_ChatMessageItem m, bool mine) {
    final parsed = _TelegramCallLogMeta.tryParse(m.mediaMeta, m.text, m.senderId);
    final isVideo = parsed.callType == 'video';
    final isOutgoing = YanRoleDataCatalog.isSameParticipant(
      parsed.callerId.isNotEmpty ? parsed.callerId : m.senderId,
      _myUserId,
    );
    final isMissedOrFailed = parsed.status == 'missed' ||
        parsed.status == 'declined' ||
        parsed.status == 'canceled';

    String titleText;
    if (parsed.status == 'completed') {
      titleText = isOutgoing
          ? (isVideo ? 'Chiquvchi video qo‘ng‘iroq' : 'Chiquvchi audio qo‘ng‘iroq')
          : (isVideo ? 'Kiruvchi video qo‘ng‘iroq' : 'Kiruvchi audio qo‘ng‘iroq');
    } else if (parsed.status == 'declined') {
      titleText = isOutgoing
          ? 'Rad etilgan qo‘ng‘iroq'
          : 'Javobsiz / Rad etilgan qo‘ng‘iroq';
    } else if (parsed.status == 'canceled') {
      titleText = isOutgoing
          ? 'Bekor qilingan qo‘ng‘iroq'
          : 'O‘tkazib yuborilgan qo‘ng‘iroq';
    } else {
      titleText = isOutgoing
          ? 'Javobsiz qo‘ng‘iroq'
          : 'O‘tkazib yuborilgan qo‘ng‘iroq';
    }

    final subtitleText = parsed.status == 'completed'
        ? '${parsed.formattedDuration} • Himoyalangan'
        : (isVideo ? 'HD Video • Javob berilmadi' : 'Ovozli aloqa • Javob berilmadi');

    final arrowIcon = isOutgoing
        ? Icons.call_made_rounded
        : (isMissedOrFailed ? Icons.call_missed_rounded : Icons.call_received_rounded);
    final arrowColor = isMissedOrFailed
        ? (mine ? const Color(0xFFFFB4AB) : YanColors.destructiveRed)
        : (mine ? const Color(0xFF6EE7B7) : YanColors.successGreen);

    return GestureDetector(
      onTap: () => _startE2eeCall(isVideo: isVideo),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: mine
              ? Colors.white.withValues(alpha: 0.14)
              : YanColors.lightBlue,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isMissedOrFailed
                    ? YanColors.destructiveRed.withValues(
                        alpha: mine ? 0.85 : 0.14,
                      )
                    : (mine
                          ? Colors.white.withValues(alpha: 0.22)
                          : YanColors.primaryBlue.withValues(alpha: 0.14)),
              ),
              child: Icon(
                isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                size: 20,
                color: isMissedOrFailed
                    ? (mine ? Colors.white : YanColors.destructiveRed)
                    : (mine ? Colors.white : YanColors.primaryBlue),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    titleText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: mine ? Colors.white : YanColors.primaryNavy,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(arrowIcon, size: 14, color: arrowColor),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          subtitleText,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.2,
                            fontWeight: FontWeight.w700,
                            color: mine
                                ? Colors.white.withValues(alpha: 0.88)
                                : YanColors.mutedText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: mine
                    ? Colors.white.withValues(alpha: 0.2)
                    : YanColors.white,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'Qayta terish',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: mine ? Colors.white : YanColors.primaryBlue,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractiveArizaDeliveryControls(
    _ChatMessageItem m,
    _ArizaFileDeliveryMeta meta,
  ) {
    final now = DateTime.now();
    final isAccepted = meta.isEffectivelyAccepted(now);
    final isRejected = meta.status == 'rejected';
    final isAdvocate = widget.profile.role == UserRole.advokat;
    final isSender = YanRoleDataCatalog.isSameParticipant(
      m.senderId,
      _myUserId,
    );
    final canClientDecide = !isAdvocate && !isSender;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.insert_drive_file_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      meta.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),

              if (meta.status == 'null' && meta.sentAtDateTime != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.timer_outlined,
                          size: 14, color: Colors.white),
                      const SizedBox(width: 5),
                      Text(
                        'Javob muddati: ${_formatArizaResponseCountdown(meta.sentAtDateTime!, now)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),

              // Before confirmation: opens the WATERMARKED copy directly in phone viewer!
              if (!isAccepted)
                GestureDetector(
                  onTap: () => _openArizaFileInPhoneViewer(
                    meta,
                    forceWatermarked: true,
                  ),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(
                          Icons.visibility_rounded,
                          size: 16,
                          color: YanColors.primaryNavy,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Ko‘rish (ko‘rik nusxasi)',
                          style: TextStyle(
                            fontSize: 12.2,
                            fontWeight: FontWeight.w900,
                            color: YanColors.primaryNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                // AFTER ACCEPTANCE: "Ko'rish", "Saqlash" (in phone memory), and "Ulashish" (all apps) for the ORIGINAL file!
                Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _openArizaFileInPhoneViewer(
                          meta,
                          forceWatermarked: false,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8.5),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.visibility_rounded,
                                size: 14,
                                color: YanColors.primaryNavy,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Ko‘rish',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: YanColors.primaryNavy,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _handleSaveAcceptedArizaButton(m, meta),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8.5),
                          decoration: BoxDecoration(
                            color: YanColors.primaryNavy,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.download_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Saqlash',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _handleShareAcceptedArizaButton(m, meta),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8.5),
                          decoration: BoxDecoration(
                            color: YanColors.primaryBlue,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.share_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Ulashish',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        if (!isAccepted && !isRejected) ...<Widget>[
          if (canClientDecide) ...<Widget>[
            const Text(
              'Arizani "Ko‘rish" orqali tekshirib, tasdiqlang yoki rad eting:',
              style: TextStyle(
                fontSize: 11.2,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 7),
            Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    onTap: () => _acceptArizaDelivery(m, meta),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: Color(0xFF0A936B),
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Qabul qilish',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0A936B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () => _promptMandatoryRejectionReasonDialog(m, meta),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: YanColors.destructiveRed,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            Icons.cancel_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Rad etish',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
              ),
              child: const Row(
                children: <Widget>[
                  Icon(
                    Icons.hourglass_top_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                  SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Mijoz tomonidan ko‘rib chiqilmoqda • Tasdiqlash kutilmoqda',
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ] else if (isRejected) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: YanColors.destructiveRed.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  '❌ RAD ETILDI • Taymer davom etmoqda',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                if (meta.rejectionReason.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    'Sababi: ${meta.rejectionReason}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ] else if (isAccepted) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(
                      Icons.verified_rounded,
                      size: 16,
                      color: Color(0xFF0A936B),
                    ),
                    SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'QABUL QILINDI • Saqlash va Ulashish ochildi',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0A936B),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  canClientDecide
                      ? (meta.ratedStars == 0
                            ? 'Advokat ishini 5 yulduz bilan baholang (bosing):'
                            : 'Sizning bahoyingiz: ${meta.ratedStars} / 5 yulduz')
                      : (meta.ratedStars == 0
                            ? 'Mijoz bahosi kutilmoqda'
                            : 'Mijoz bahosi: ${meta.ratedStars} / 5 yulduz'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: YanColors.primaryNavy,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List<Widget>.generate(5, (idx) {
                    final starNumber = idx + 1;
                    final isFilled = starNumber <= meta.ratedStars;
                    return GestureDetector(
                      onTap: (canClientDecide && meta.ratedStars == 0)
                          ? () =>
                                _openFiveEmptyStarsRatingSheet(m, meta,
                                    initialStars: starNumber)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          isFilled
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: 30,
                          color: isFilled
                              ? const Color(0xFFF59E0B)
                              : YanColors.primaryBlue,
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: <Widget>[
        // Top Header
        Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          decoration: const BoxDecoration(
            color: YanColors.white,
            border: Border(bottom: BorderSide(color: Color(0xFFE5EFFA))),
          ),
          child: Row(
            children: <Widget>[
              if (!widget.isEmbeddedTab) ...<Widget>[
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: YanColors.lightBlue,
                    ),
                    child: const Icon(
                      Icons.arrow_back_rounded,
                      size: 18,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openPeerProfileAndDocumentsSheet,
                  child: Row(
                    children: <Widget>[
                      _LawyerAvatarPortrait(
                        initials: widget.lawyer.initials,
                        avatarBase64: widget.lawyer.avatarBase64,
                        avatarUrl: widget.lawyer.avatarUrl,
                        isOnline: _isPeerOnline && _isMyAppInForeground,
                        size: 40,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    widget.lawyer.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: YanColors.primaryNavy,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 3),
                                const Icon(
                                  Icons.verified_rounded,
                                  size: 14,
                                  color: YanColors.primaryBlue,
                                ),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () => showE2eeSafetySheet(
                                    context,
                                    peerName: widget.lawyer.fullName,
                                    peerUserId: _peerUserId,
                                    roomKey: _roomKey,
                                  ),
                                  child: Icon(
                                    CupertinoIcons.lock_shield_fill,
                                    size: 14,
                                    color: _isE2eeV2Active
                                        ? YanColors.successGreen
                                        : const Color(0xFFD97706),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _peerPresenceSubtitle,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: (_isPeerOnline && _isMyAppInForeground)
                                      ? YanColors.successGreen
                                      : YanColors.mutedText,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ValueListenableBuilder<List<AdvocateClientLink>>(
                valueListenable: ContractLinkRepository.instance.links,
                builder: (context, _, __) {
                  final linked = ContractLinkRepository.instance.isLinked(
                    _myUserId,
                    _peerUserId,
                  );
                  if (linked) {
                    final isAdv = widget.profile.roleType == UserRole.advokat;
                    final advId = isAdv ? _myUserId : _peerUserId;
                    final cliId = isAdv ? _peerUserId : _myUserId;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        GestureDetector(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => CaseProgressStepperPage(
                                  advocateId: advId,
                                  clientId: cliId,
                                  peerName: widget.lawyer.fullName,
                                  isAdvocate: isAdv,
                                ),
                              ),
                            );
                          },
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: YanColors.lightBlue,
                              shape: BoxShape.circle,
                              border: Border.all(color: YanColors.border),
                            ),
                            child: const Icon(
                              Icons.timeline_rounded,
                              size: 18,
                              color: YanColors.primaryBlue,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        GestureDetector(
                          onTap: () => _startE2eeCall(isVideo: false),
                          onLongPress: _openCallOptionsSheet,
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: YanColors.lightBlue,
                              shape: BoxShape.circle,
                              border: Border.all(color: YanColors.border),
                            ),
                            child: const Icon(
                              Icons.call_rounded,
                              size: 18,
                              color: YanColors.primaryBlue,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        GestureDetector(
                          onTap: () => _startE2eeCall(isVideo: true),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: const BoxDecoration(
                              color: YanColors.primaryBlue,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.videocam_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                  return GestureDetector(
                    onTap: _openInChatContractInvitationSheet,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: <Color>[Color(0xFF10B981), Color(0xFF059669)],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: const Color(0xFF10B981).withValues(alpha: 0.28),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.handshake_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Shartnoma',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        // E2EE Security Banner
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: YanColors.lightBlue.withValues(alpha: 0.7),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Icon(
                Icons.lock_rounded,
                size: 12,
                color: YanColors.primaryBlue,
              ),
              const SizedBox(width: 6),
              const Flexible(
                child: Text(
                  'Himoyalangan yozishma va rasmiy hujjat almashinuvi',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.3,
                    fontWeight: FontWeight.w700,
                    color: YanColors.primaryNavy,
                  ),
                ),
              ),
              if (_isSyncingHistory) ...<Widget>[
                const SizedBox(width: 6),
                const CupertinoActivityIndicator(radius: 6),
              ],
            ],
          ),
        ),

        // Live 30-Minute Ariza Countdown Banner (Visible to both Advocate & Client!)
        ValueListenableBuilder<List<ArizaOrderItem>>(
          valueListenable: YanRoleDataCatalog.arizaOrders,
          builder: (context, orders, _) {
            final roomOrders = orders.where((o) {
              final cMatch =
                  YanRoleDataCatalog.isSameParticipant(o.clientId, _myUserId) ||
                  YanRoleDataCatalog.isSameParticipant(o.clientId, _peerUserId);
              final aMatch =
                  YanRoleDataCatalog.isSameParticipant(
                    o.advocateId,
                    _myUserId,
                  ) ||
                  YanRoleDataCatalog.isSameParticipant(
                    o.advocateId,
                    _peerUserId,
                  );
              return cMatch && aMatch;
            }).toList();
            if (roomOrders.isEmpty) return const SizedBox.shrink();
            final latestOrder = roomOrders.first;
            final now = DateTime.now();
            final isDone = latestOrder.isEffectivelyCompleted(now);
            final isLate = latestOrder.isAdvocateLate(now);
            final badgeColor = isDone
                ? const Color(0xFF0A936B)
                : isLate
                ? YanColors.destructiveRed
                : const Color(0xFFD97706);
            final bgColor = isDone
                ? YanColors.successGreen.withValues(alpha: 0.14)
                : isLate
                ? YanColors.destructiveRed.withValues(alpha: 0.12)
                : const Color(0xFFFFF4E5);

            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: bgColor,
                border: Border(
                  bottom: BorderSide(color: badgeColor.withValues(alpha: 0.25)),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    isDone
                        ? Icons.check_circle_rounded
                        : isLate
                        ? Icons.warning_amber_rounded
                        : Icons.timer_rounded,
                    size: 16,
                    color: badgeColor,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Ariza (${latestOrder.id}): ${latestOrder.formatCountdown(now)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),

        // Messages List
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            itemCount: _messages.length,
            itemBuilder: (context, index) {
              final m = _messages[index];
              final mine = m.isMine(_myUserId);
              final isArizaPkg = m.isStructuredArizaPackage;
              final isAutoWelcome = m.isAutoWelcomeMessage;
              final arizaMeta = m.arizaDeliveryMeta;
              final isReadyAriza = arizaMeta != null;
              final chatFileMeta = _parseChatFileMeta(m.mediaMeta);

              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: GestureDetector(
                  onTap: () => _showMessageDetailsSheet(m),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 11),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    constraints: BoxConstraints(
                      maxWidth: (isArizaPkg || isReadyAriza) ? 335 : 310,
                    ),
                    decoration: BoxDecoration(
                      color: isReadyAriza
                          ? (arizaMeta.status == 'rejected'
                                ? const Color(0xFFB91C1C)
                                : const Color(0xFF0A936B))
                          : isArizaPkg
                          ? YanColors.primaryNavy
                          : (mine ? YanColors.primaryBlue : YanColors.white),
                      borderRadius: BorderRadius.circular(20),
                      border: (mine || isArizaPkg || isReadyAriza)
                          ? null
                          : Border.all(color: YanColors.border),
                      boxShadow: const <BoxShadow>[
                        BoxShadow(
                          color: Color(0x0B0E2A54),
                          blurRadius: 10,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (isArizaPkg) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: YanColors.primaryBlue,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.gavel_rounded,
                                  size: 12,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  'RASMIY ARIZA BUYURTMASI • 30 DAQIQA',
                                  style: TextStyle(
                                    fontSize: 9.8,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ] else if (isAutoWelcome) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: YanColors.lightBlue,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.schedule_rounded,
                                  size: 12,
                                  color: YanColors.primaryBlue,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  'AVTOMATIK QABUL • 30 DAQIQA MUDDAT',
                                  style: TextStyle(
                                    fontSize: 9.8,
                                    fontWeight: FontWeight.w900,
                                    color: YanColors.primaryBlue,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 7),
                        ] else if (isReadyAriza) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  arizaMeta.status == 'rejected'
                                      ? Icons.cancel_rounded
                                      : Icons.verified_rounded,
                                  size: 12,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  arizaMeta.isEffectivelyAccepted(DateTime.now())
                                      ? '#ARIZA • MIJOZ QABUL QILDI'
                                      : arizaMeta.status == 'rejected'
                                      ? '#ARIZA • RAD ETILDI'
                                      : '#ARIZA • TASDIQLASH KUTILMOQDA',
                                  style: const TextStyle(
                                    fontSize: 9.8,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 7),
                        ] else if (ContractInvitation.tryDecodeChatMeta(m.mediaMeta) != null) ...<Widget>[
                          _buildContractInvitationCard(
                            ContractInvitation.tryDecodeChatMeta(m.mediaMeta)!,
                          ),
                        ] else if (ConsultationBooking.tryDecodeChatMeta(m.mediaMeta) != null) ...<Widget>[
                          _buildConsultationBookingCard(
                            m,
                            ConsultationBooking.tryDecodeChatMeta(m.mediaMeta)!,
                          ),
                        ] else if (m.mediaType == _ChatMediaType.callLog) ...<Widget>[
                          _buildTelegramCallLogCard(m, mine),
                        ] else if (m.mediaType != _ChatMediaType.text &&
                            chatFileMeta == null) ...<Widget>[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                m.mediaType == _ChatMediaType.voice
                                    ? Icons.mic_rounded
                                    : m.mediaType == _ChatMediaType.video
                                    ? Icons.videocam_rounded
                                    : m.mediaType == _ChatMediaType.image
                                    ? Icons.image_rounded
                                    : Icons.description_rounded,
                                size: 16,
                                color: mine
                                    ? Colors.white
                                    : YanColors.primaryBlue,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  m.mediaMeta ?? 'Fayl',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: mine
                                        ? Colors.white.withValues(alpha: 0.92)
                                        : YanColors.primaryBlue,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                        ],
                        if (m.mediaType != _ChatMediaType.callLog &&
                            ContractInvitation.tryDecodeChatMeta(m.mediaMeta) == null &&
                            ConsultationBooking.tryDecodeChatMeta(m.mediaMeta) == null &&
                            (chatFileMeta == null ||
                                (m.text.trim().isNotEmpty &&
                                    m.text.trim() !=
                                        (chatFileMeta['name'] ?? '').trim())))
                          Text(
                            m.text,
                            style: TextStyle(
                              fontSize: 13.1,
                              fontWeight: FontWeight.w600,
                              color: (mine || isArizaPkg || isReadyAriza)
                                  ? Colors.white
                                  : YanColors.primaryNavy,
                              height: 1.42,
                            ),
                          ),
                        if (chatFileMeta != null) ...<Widget>[
                          if (m.text.trim().isNotEmpty &&
                              m.text.trim() != (chatFileMeta['name'] ?? '').trim())
                            const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: mine
                                  ? Colors.white.withValues(alpha: 0.14)
                                  : YanColors.lightBlue,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  m.mediaType == _ChatMediaType.image
                                      ? Icons.image_rounded
                                      : m.mediaType == _ChatMediaType.video
                                      ? Icons.videocam_rounded
                                      : Icons.insert_drive_file_rounded,
                                  color: mine
                                      ? Colors.white
                                      : YanColors.primaryBlue,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    chatFileMeta['name'] ?? m.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: mine
                                          ? Colors.white
                                          : YanColors.primaryNavy,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Ochish',
                                  onPressed: () => _openChatFile(chatFileMeta),
                                  icon: Icon(
                                    Icons.open_in_new_rounded,
                                    color: mine
                                        ? Colors.white
                                        : YanColors.primaryBlue,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Ulashish',
                                  onPressed: () => _shareChatFile(chatFileMeta),
                                  icon: Icon(
                                    Icons.share_rounded,
                                    color: mine
                                        ? Colors.white
                                        : YanColors.primaryBlue,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (isReadyAriza)
                          _buildInteractiveArizaDeliveryControls(m, arizaMeta),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 10,
                              color: (mine || isArizaPkg || isReadyAriza)
                                  ? Colors.white.withValues(alpha: 0.72)
                                  : YanColors.subtleText,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              m.formattedSentTime,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: (mine || isArizaPkg || isReadyAriza)
                                    ? Colors.white.withValues(alpha: 0.82)
                                    : YanColors.mutedText,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              m.isSeen
                                  ? Icons.done_all_rounded
                                  : Icons.check_rounded,
                              size: 13.5,
                              color: m.isSeen
                                  ? ((mine || isArizaPkg || isReadyAriza)
                                        ? Colors.white
                                        : YanColors.successGreen)
                                  : ((mine || isArizaPkg || isReadyAriza)
                                        ? Colors.white.withValues(alpha: 0.75)
                                        : YanColors.subtleText),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              m.isSeen ? 'O‘qildi' : 'Yuborildi',
                              style: TextStyle(
                                fontSize: 9.8,
                                fontWeight: FontWeight.w700,
                                color: m.isSeen
                                    ? ((mine || isArizaPkg || isReadyAriza)
                                          ? Colors.white
                                          : YanColors.successGreen)
                                    : ((mine || isArizaPkg || isReadyAriza)
                                          ? Colors.white.withValues(alpha: 0.75)
                                          : YanColors.subtleText),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        // Input Composer
        Container(
          padding: EdgeInsets.fromLTRB(
            12,
            10,
            12,
            widget.isEmbeddedTab ? 96 : 14,
          ),
          decoration: const BoxDecoration(
            color: YanColors.white,
            border: Border(top: BorderSide(color: Color(0xFFE5EFFA))),
          ),
          child: Row(
            children: <Widget>[
              GestureDetector(
                onTap: _showAttachmentSheet,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: YanColors.lightBlue,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.attach_file_rounded,
                    color: YanColors.primaryBlue,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _msgController,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: InputDecoration(
                    hintText:
                        'Xabar yozing...',
                    hintStyle: const TextStyle(
                      fontSize: 12.8,
                      color: YanColors.mutedText,
                    ),
                    filled: true,
                    fillColor: YanColors.lightBlue,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _sendMessage,
                child: Container(
                  width: 44,
                  height: 42,
                  decoration: BoxDecoration(
                    color: YanColors.primaryBlue,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.send_rounded,
                    color: Colors.white,
                    size: 19,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (widget.isEmbeddedTab) {
      return content;
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: YanColors.white,
        body: SafeArea(child: content),
      ),
    );
  }
}

// ============================================================================
// TELEGRAM-GRADE GLOBAL E2EE CALL ENGINE, FULL-SCREEN RINGING & CALL STATISTICS
// ============================================================================

class _TelegramCallOutcome {
  final String callId;
  final String status; // 'completed', 'missed', 'declined', 'canceled'
  final int durationSeconds;
  final bool wasVideo;

  const _TelegramCallOutcome({
    required this.callId,
    required this.status,
    required this.durationSeconds,
    required this.wasVideo,
  });

  String get formattedDuration {
    final mins = (durationSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (durationSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String get summaryTitle {
    final kind = wasVideo ? 'Video qo‘ng‘iroq' : 'Audio qo‘ng‘iroq';
    switch (status) {
      case 'completed':
        return '$kind ($formattedDuration)';
      case 'declined':
        return 'Rad etilgan ${kind.toLowerCase()}';
      case 'canceled':
        return 'Bekor qilingan ${kind.toLowerCase()}';
      case 'missed':
      default:
        return 'Javobsiz ${kind.toLowerCase()}';
    }
  }
}

class _TelegramCallLogMeta {
  final String callId;
  final String callType; // 'audio' | 'video'
  final String status; // 'completed' | 'missed' | 'declined' | 'canceled'
  final int durationSeconds;
  final String callerId;

  const _TelegramCallLogMeta({
    required this.callId,
    required this.callType,
    required this.status,
    required this.durationSeconds,
    required this.callerId,
  });

  String get formattedDuration {
    final mins = (durationSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (durationSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String encode() {
    return 'CALL_LOG_V2|id:${Uri.encodeComponent(callId)}|type:$callType|status:$status|dur:$durationSeconds|caller:${Uri.encodeComponent(callerId)}';
  }

  static _TelegramCallLogMeta tryParse(
    String? rawMeta,
    String fallbackText,
    String fallbackSenderId,
  ) {
    if (rawMeta != null && rawMeta.startsWith('CALL_LOG_V2|')) {
      final map = <String, String>{};
      for (final part in rawMeta.split('|').skip(1)) {
        final idx = part.indexOf(':');
        if (idx > 0) {
          map[part.substring(0, idx)] = Uri.decodeComponent(
            part.substring(idx + 1),
          );
        }
      }
      return _TelegramCallLogMeta(
        callId: map['id'] ?? 'CALL',
        callType: map['type'] ?? 'audio',
        status: map['status'] ?? 'completed',
        durationSeconds: int.tryParse(map['dur'] ?? '0') ?? 0,
        callerId: map['caller'] ?? fallbackSenderId,
      );
    }
    final isVideo =
        (rawMeta?.toLowerCase().contains('video') ?? false) ||
        fallbackText.toLowerCase().contains('video');
    var dur = 0;
    final match = RegExp(r'(\d{2}):(\d{2})').firstMatch(rawMeta ?? fallbackText);
    if (match != null) {
      final m = int.tryParse(match.group(1) ?? '0') ?? 0;
      final s = int.tryParse(match.group(2) ?? '0') ?? 0;
      dur = m * 60 + s;
    }
    return _TelegramCallLogMeta(
      callId: 'LEGACY',
      callType: isVideo ? 'video' : 'audio',
      status: dur > 0 ? 'completed' : 'missed',
      durationSeconds: dur,
      callerId: fallbackSenderId,
    );
  }
}

/// Scalable Call Signaling & FCM-Ready Wake-Up Engine:
/// - Subscribes ONLY to this user's private Realtime channel (`yan360_call_inbox_<myId>`)
///   instead of a shared global bus (prevents N*N Realtime message amplification at scale).
/// - Zero background DB polling timer: checks `profiles.public_key` ONLY once on startup
///   and once when returning to foreground (`AppLifecycleState.resumed`).
/// - Ready for Firebase Cloud Messaging (FCM): pass incoming push data to `handleFcmCallPayload()`.
class _YanGlobalCallCenter with WidgetsBindingObserver {
  _YanGlobalCallCenter._();
  static final _YanGlobalCallCenter instance = _YanGlobalCallCenter._();

  RealtimeChannel? _myInboxChannel;
  String? _subscribedInboxUserId;
  bool _lifecycleAttached = false;
  String? _activeCallId;
  final Set<String> _handledCallIds = <String>{};
  final Set<String> _handledEnvelopeSignalKeys = <String>{};
  final Map<String, RealtimeChannel> _peerSendChannels = <String, RealtimeChannel>{};
  final Map<String, Completer<void>> _peerJoinCompleters =
      <String, Completer<void>>{};
  final ValueNotifier<Map<String, dynamic>?> latestSignalNotifier =
      ValueNotifier<Map<String, dynamic>?>(null);

  String _resolveMyId([String? overrideId]) {
    if (overrideId != null && overrideId.trim().isNotEmpty) {
      return overrideId.trim();
    }
    final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
    if (authId.trim().isNotEmpty) return authId.trim();
    return userProfile.value.clientId.trim();
  }

  String _inboxTopicFor(String userId) {
    final clean = userId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'yan360_call_inbox_$clean';
  }

  void startGlobalListening() {
    if (!_lifecycleAttached) {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleAttached = true;
    }

    PushNotificationService.instance.onCallKitAccept = (callData) {
      handleIncomingSignalPayload(callData, autoAcceptFromCallKit: true);
    };
    PushNotificationService.instance.onCallKitDecline = (callData) {
      final callId = (callData['call_id']?.toString() ?? '').trim();
      final callerId = (callData['caller_id']?.toString() ?? '').trim();
      final myId = _resolveMyId();
      if (callId.isNotEmpty && callerId.isNotEmpty && myId.isNotEmpty) {
        dispatchCallSignal(
          callId: callId,
          action: 'decline',
          callerId: callerId,
          callerName: callData['caller_name']?.toString() ?? 'YAN360',
          callerInitials: callData['caller_initials']?.toString() ?? 'Y',
          calleeId: myId,
          calleeName: userProfile.value.displayName,
          roomKey: callData['room_key']?.toString() ??
              _YanE2eeCryptoEngine.buildCanonicalRoomKey(myId, callerId),
          isVideo: callData['call_type'] == 'video',
          targetPeerId: callerId,
        );
      }
      PushNotificationService.instance.endCallKitCall(callId);
    };

    PushNotificationService.instance.consumePendingAcceptedCall().then((pending) {
      if (pending != null && pending.isNotEmpty) {
        handleIncomingSignalPayload(pending, autoAcceptFromCallKit: true);
      }
    });

    final myId = _resolveMyId();
    if (myId.isEmpty) return;

    if (_myInboxChannel == null || _subscribedInboxUserId != myId) {
      final oldChannel = _myInboxChannel;
      if (oldChannel != null) {
        try {
          Supabase.instance.client.removeChannel(oldChannel);
        } catch (_) {}
      }
      try {
        final ch = Supabase.instance.client.channel(
          _inboxTopicFor(myId),
          opts: const RealtimeChannelConfig(self: false, ack: false),
        );
        ch
            .onBroadcast(
              event: 'call_signal',
              callback: (payload) {
                handleIncomingSignalPayload(Map<String, dynamic>.from(payload));
              },
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'profiles',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'id',
                value: myId,
              ),
              callback: (_) {
                _checkPendingCallEnvelopeOnce();
              },
            )
            .subscribe();
        _myInboxChannel = ch;
        _subscribedInboxUserId = myId;
      } catch (e) {
        debugPrint('Call inbox channel subscribe warning: $e');
      }
    }

    // One-shot check on app launch (no repeating 1.6s timer!)
    _checkPendingCallEnvelopeOnce();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      startGlobalListening();
    }
  }

  /// Entry point for Firebase Cloud Messaging (FCM) push notifications:
  /// Call `_YanGlobalCallCenter.instance.handleFcmCallPayload(message.data)`
  /// from `FirebaseMessaging.onMessage` / `onMessageOpenedApp`.
  void handleFcmCallPayload(Map<String, dynamic> fcmData) {
    if (fcmData.isEmpty) return;
    handleIncomingSignalPayload(Map<String, dynamic>.from(fcmData));
  }

  void markCallActive(String callId) {
    _activeCallId = callId;
    _handledCallIds.add(callId);
  }

  void clearActiveCall(String callId) {
    PushNotificationService.instance.endCallKitCall(callId);
    if (_activeCallId == callId) {
      _activeCallId = null;
    }
  }

  Future<void> _broadcastToPeerInbox(
    String targetUserId,
    Map<String, dynamic> payload,
  ) async {
    final cleanId = targetUserId.trim();
    if (cleanId.isEmpty) return;
    try {
      var ch = _peerSendChannels[cleanId];
      var joined = _peerJoinCompleters[cleanId];
      if (ch == null || joined == null) {
        joined = Completer<void>();
        _peerJoinCompleters[cleanId] = joined;
        ch = Supabase.instance.client.channel(
          _inboxTopicFor(cleanId),
          opts: const RealtimeChannelConfig(self: false, ack: false),
        );
        ch.subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.subscribed &&
              !joined!.isCompleted) {
            joined.complete();
          }
        });
        _peerSendChannels[cleanId] = ch;
        if (_peerSendChannels.length > 20) {
          final oldestKey = _peerSendChannels.keys.first;
          final oldestCh = _peerSendChannels.remove(oldestKey);
          _peerJoinCompleters.remove(oldestKey);
          if (oldestCh != null) {
            Supabase.instance.client.removeChannel(oldestCh);
          }
        }
      }
      // Every concurrent caller (e.g. ringing + accept on cold-start) MUST wait
      // until the WebSocket channel is actually subscribed before broadcasting.
      if (!joined.isCompleted) {
        await joined.future.timeout(
          const Duration(milliseconds: 2500),
          onTimeout: () {},
        );
      }
      await ch.sendBroadcastMessage(
        event: 'call_signal',
        payload: payload,
      );
    } catch (e) {
      debugPrint('Peer inbox broadcast warning: $e');
    }
  }

  Future<void> _triggerFcmPushIfEnabled(
    String targetUserId,
    Map<String, dynamic> payload,
  ) async {
    final action = (payload['action']?.toString() ?? '').trim();
    if (action == 'invite') {
      await PushNotificationService.instance.sendIncomingCallPush(
        targetUserId: targetUserId,
        callSignal: payload,
      );
    } else if (action == 'cancel' || action == 'hangup') {
      final callId = (payload['call_id']?.toString() ?? '').trim();
      await PushNotificationService.instance.sendCallCancelPush(
        targetUserId: targetUserId,
        callId: callId,
      );
    }
  }

  Future<void> dispatchCallSignal({
    required String callId,
    required String action, // 'invite' | 'ringing' | 'accept' | 'decline' | 'cancel' | 'hangup' | 'media_state' | 'webrtc_offer' | 'webrtc_answer' | 'webrtc_ice'
    required String callerId,
    required String callerName,
    required String callerInitials,
    required String calleeId,
    required String calleeName,
    required String roomKey,
    required bool isVideo,
    int durationSeconds = 0,
    bool isMuted = false,
    Map<String, dynamic>? webrtcData,
    RealtimeChannel? roomChannel,
    String? targetPeerId,
    String? consultationId,
    DateTime? consultationDeadlineAt,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final payload = <String, dynamic>{
      'call_id': callId,
      'action': action,
      'call_type': isVideo ? 'video' : 'audio',
      'caller_id': callerId,
      'caller_name': callerName,
      'caller_initials': callerInitials,
      'callee_id': calleeId,
      'callee_name': calleeName,
      'room_key': roomKey,
      'duration': durationSeconds,
      'is_muted': isMuted,
      if (webrtcData != null) 'webrtc': webrtcData,
      if (consultationId != null) 'consultation_id': consultationId,
      if (consultationDeadlineAt != null)
        'consultation_deadline_iso': consultationDeadlineAt.toUtc().toIso8601String(),
      'timestamp': nowIso,
    };

    final myId = _resolveMyId();
    final targetProfileId = (targetPeerId != null && targetPeerId.trim().isNotEmpty)
        ? targetPeerId.trim()
        : (myId.isNotEmpty && YanRoleDataCatalog.isSameParticipant(myId, callerId))
            ? calleeId
            : (myId.isNotEmpty && YanRoleDataCatalog.isSameParticipant(myId, calleeId))
                ? callerId
                : ((action == 'invite' || action == 'cancel') ? calleeId : callerId);

    // 1. Send directly to target peer's private Realtime inbox (zero fan-out to other users)
    await _broadcastToPeerInbox(targetProfileId, payload);

    // 2. Also send on active chat room channel if open
    try {
      await roomChannel?.sendBroadcastMessage(
        event: 'call_signal',
        payload: payload,
      );
    } catch (_) {}

    // 3. Persist invite/cancel/hangup/decline once in profile envelope for app-resume recovery,
    //    and trigger FCM push notification on invite when enabled.
    if (targetProfileId.trim().isNotEmpty &&
        (action == 'invite' ||
            action == 'accept' ||
            action == 'cancel' ||
            action == 'decline' ||
            action == 'hangup')) {
      await _writeSignalToProfileEnvelope(targetProfileId, payload);
      if (action == 'invite' || action == 'cancel' || action == 'hangup') {
        await _triggerFcmPushIfEnabled(targetProfileId, payload);
      }
    }
  }

  Future<void> _writeSignalToProfileEnvelope(
    String targetUserId,
    Map<String, dynamic> signalPayload,
  ) async {
    try {
      final row = await Supabase.instance.client
          .from('profiles')
          .select('id, public_key')
          .eq('id', targetUserId)
          .maybeSingle();
      if (row == null) return;
      final existingPubKey = row['public_key']?.toString();
      final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(existingPubKey);
      env['active_call_signal'] = signalPayload;
      final newPubKey = _YanE2eeCryptoEngine.encodeProfileEnvelope(
        existingPubKey,
        env,
      );
      await Supabase.instance.client
          .from('profiles')
          .update(<String, dynamic>{'public_key': newPubKey})
          .eq('id', targetUserId);
    } catch (_) {}
  }

  /// Lightweight one-shot check (runs ONLY on app launch / foreground resume — never on a timer).
  Future<void> _checkPendingCallEnvelopeOnce() async {
    final myId = _resolveMyId();
    if (myId.isEmpty) return;
    try {
      final row = await Supabase.instance.client
          .from('profiles')
          .select('public_key')
          .eq('id', myId)
          .maybeSingle();
      if (row == null) return;
      final pubKey = row['public_key']?.toString();
      if (pubKey == null ||
          !pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
        return;
      }
      final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);
      final rawSig = env['active_call_signal'];
      if (rawSig is Map) {
        final sig = Map<String, dynamic>.from(rawSig);
        final sigCallId = sig['call_id']?.toString() ?? '';
        final sigAction = sig['action']?.toString() ?? '';
        final sigTs = sig['timestamp']?.toString() ?? '';
        if (sigCallId.isEmpty || sigAction.isEmpty) return;

        final dedupKey = '$sigCallId|$sigAction|$sigTs';
        if (!_handledEnvelopeSignalKeys.add(dedupKey)) return;
        if (_handledEnvelopeSignalKeys.length > 256) {
          _handledEnvelopeSignalKeys.remove(_handledEnvelopeSignalKeys.first);
        }

        if (sigAction == 'invite' &&
            (_activeCallId != null || _handledCallIds.contains(sigCallId))) {
          return;
        }

        final ts = DateTime.tryParse(sigTs);
        if (ts != null &&
            DateTime.now().toUtc().difference(ts).inSeconds <= 35) {
          handleIncomingSignalPayload(sig, myUserIdOverride: myId);
        }
      }
    } catch (_) {}
  }

  void handleIncomingSignalPayload(
    Map<String, dynamic> payload, {
    String? myUserIdOverride,
    bool autoAcceptFromCallKit = false,
  }) {
    final myId = _resolveMyId(myUserIdOverride);
    if (myId.isEmpty) return;

    final callId = payload['call_id']?.toString() ?? '';
    final rawAction = payload['action']?.toString() ?? '';
    final action = rawAction.isNotEmpty
        ? rawAction
        : (payload['type']?.toString() == 'incoming_call' ? 'invite' : '');
    final callerId = payload['caller_id']?.toString() ?? '';
    final calleeId = payload['callee_id']?.toString() ?? '';

    final isForMeAsCallee =
        calleeId.isEmpty ||
        YanRoleDataCatalog.isSameParticipant(calleeId, myId);
    final isForMeAsCaller = YanRoleDataCatalog.isSameParticipant(
      callerId,
      myId,
    );

    if (!isForMeAsCallee && !isForMeAsCaller) return;

    // Broadcast to any open _E2eeLiveCallScreen
    latestSignalNotifier.value = payload;

    // If this is a new incoming call invite for me and I am not already in this call,
    // immediately present the full-screen Telegram Incoming Call Ringing screen!
    if (action == 'invite' &&
        !isForMeAsCaller &&
        isForMeAsCallee &&
        callId.isNotEmpty &&
        _activeCallId == null &&
        !_handledCallIds.contains(callId)) {
      _handledCallIds.add(callId);
      _activeCallId = callId;

      final callerName =
          payload['caller_name']?.toString() ?? 'YAN360 Foydalanuvchisi';
      final callerInitials =
          payload['caller_initials']?.toString() ??
          (callerName.isNotEmpty ? callerName[0].toUpperCase() : 'Y');
      final isVideo = payload['call_type'] == 'video';
      final roomKey =
          payload['room_key']?.toString() ??
          _YanE2eeCryptoEngine.buildCanonicalRoomKey(myId, callerId);

      // Notify caller that our phone is ringing (skip if user already pressed Accept on CallKit)
      if (!autoAcceptFromCallKit)
        dispatchCallSignal(
        callId: callId,
        action: 'ringing',
        callerId: callerId,
        callerName: callerName,
        callerInitials: callerInitials,
        calleeId: myId,
        calleeName: userProfile.value.displayName,
        roomKey: roomKey,
        isVideo: isVideo,
        targetPeerId: callerId,
      );

      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = yanRootNavigatorKey.currentState;
        if (nav != null) {
          nav
              .push<_TelegramCallOutcome>(
                MaterialPageRoute<_TelegramCallOutcome>(
                  fullscreenDialog: true,
                  builder: (_) => _E2eeLiveCallScreen(
                    callId: callId,
                    peerId: callerId,
                    peerName: callerName,
                    peerInitials: callerInitials,
                    peerSubtitle: isVideo
                        ? 'Kiruvchi video qo‘ng‘iroq'
                        : 'Kiruvchi ovozli qo‘ng‘iroq',
                    myUserId: myId,
                    myUserName: userProfile.value.displayName,
                    roomKey: roomKey,
                    roomChannel: null,
                    isInitialVideo: isVideo,
                    isCaller: false,
                    autoAccept: autoAcceptFromCallKit,
                    consultationId: payload['consultation_id']?.toString(),
                    consultationDeadlineAt: DateTime.tryParse(
                      payload['consultation_deadline_iso']?.toString() ?? '',
                    )?.toLocal(),
                  ),
                ),
              )
              .whenComplete(() => clearActiveCall(callId));
        } else {
          clearActiveCall(callId);
        }
      });
    }
  }
}

class _YanCallForegroundService {
  static const MethodChannel _channel = MethodChannel(
    'com.yan360.app/call_service',
  );

  static Future<void> start({
    required String peerName,
    required bool isVideo,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final cleanPeer = peerName.trim();
      await _channel.invokeMethod<bool>('startCallService', <String, dynamic>{
        'title': isVideo
            ? 'YAN360 • Video qo‘ng‘iroq'
            : 'YAN360 • Ovozli qo‘ng‘iroq',
        'body': cleanPeer.isNotEmpty
            ? '$cleanPeer bilan suhbat davom etmoqda'
            : 'Qo‘ng‘iroqqa qaytish uchun bosing',
        'isVideo': isVideo,
      });
    } catch (e) {
      debugPrint('Call foreground service start warning: $e');
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopCallService');
    } catch (e) {
      debugPrint('Call foreground service stop warning: $e');
    }
  }
}

class _E2eeLiveCallScreen extends StatefulWidget {
  final String callId;
  final String peerId;
  final String peerName;
  final String peerInitials;
  final String peerSubtitle;
  final String myUserId;
  final String myUserName;
  final String roomKey;
  final RealtimeChannel? roomChannel;
  final bool isInitialVideo;
  final bool isCaller;
  final bool autoAccept;
  final String? consultationId;
  final DateTime? consultationDeadlineAt;

  const _E2eeLiveCallScreen({
    required this.callId,
    required this.peerId,
    required this.peerName,
    required this.peerInitials,
    required this.peerSubtitle,
    required this.myUserId,
    required this.myUserName,
    required this.roomKey,
    required this.roomChannel,
    required this.isInitialVideo,
    required this.isCaller,
    this.autoAccept = false,
    this.consultationId,
    this.consultationDeadlineAt,
  });

  @override
  State<_E2eeLiveCallScreen> createState() => _E2eeLiveCallScreenState();
}

enum _TelegramCallStage {
  outgoingCalling, // Caller: "Ulanmoqda..."
  outgoingRinging, // Caller: "Chaqirilmoqda..." (Callee's phone is ringing!)
  incomingRinging, // Callee: Full-screen ringing with Accept / Decline
  connected, // Active call with ticking MM:SS clock
  ended, // Brief closing state
}

class _E2eeLiveCallScreenState extends State<_E2eeLiveCallScreen>
    with SingleTickerProviderStateMixin {
  late _TelegramCallStage _stage;
  late bool _isVideoEnabled;
  bool _isPeerVideoEnabled = false;
  bool _isMuted = false;
  bool _isPeerMuted = false;
  bool _isSpeakerOn = true;
  bool _isFrontCamera = true;
  int _elapsedSeconds = 0;
  bool _closed = false;
  bool _cleaningUp = false;

  // Real WebRTC Audio & Video Streaming State
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;
  MediaStream? _localStream;
  RTCPeerConnection? _peerConnection;
  final List<RTCIceCandidate> _queuedRemoteCandidates = <RTCIceCandidate>[];
  final Set<String> _handledWebRtcSignals = <String>{};
  bool _remoteDescriptionSet = false;
  bool _webrtcOfferSent = false;
  bool _webrtcOfferInProgress = false;
  bool _incomingOfferInProgress = false;
  bool _hasRemoteVideoTrack = false;
  MediaStream? _remoteStream;
  bool _ownsRemoteStream = false;
  Future<void>? _mediaInitFuture;

  Future<void> get _mediaInitialization =>
      _mediaInitFuture ??= _initHardwareMediaAndPermissions();

  Timer? _callClockTimer;
  Timer? _ringtoneLoopTimer;
  Timer? _noAnswerTimeoutTimer;
  Timer? _peerDisconnectTimer;
  late final AnimationController _pulseController;
  late final List<String> _e2eeEmojis;

  static const List<String> _emojiPool = <String>[
    '🛡️', '🔑', '⚖️', '🏛️', '💎', '🦅', '🦁', '🌙',
    '⭐', '🔥', '🏔️', '🌊', '🍀', '👑', '🚀', '⚡',
  ];

  @override
  void initState() {
    super.initState();
    _YanGlobalCallCenter.instance.markCallActive(widget.callId);
    _isVideoEnabled = widget.isInitialVideo;
    _isPeerVideoEnabled = widget.isInitialVideo;
    _stage = widget.isCaller
        ? _TelegramCallStage.outgoingCalling
        : _TelegramCallStage.incomingRinging;

    _e2eeEmojis = _deriveVerificationEmojis('${widget.roomKey}|${widget.callId}');

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _YanGlobalCallCenter.instance.latestSignalNotifier.addListener(
      _onGlobalCallSignal,
    );

    _startRingtoneAndVibrationLoop();

    if (widget.isCaller) {
      _mediaInitFuture = _initHardwareMediaAndPermissions();
      _sendSignal('invite');
      _noAnswerTimeoutTimer = Timer(const Duration(seconds: 45), () {
        if (!_closed && _stage != _TelegramCallStage.connected) {
          _sendSignal('cancel');
          _finishCallWithOutcome('missed');
        }
      });
    } else {
      // Wait until the callee taps "Javob berish" (_acceptIncomingCall)
      // unless they already tapped "Javob berish" on the native CallKit lock screen.
      if (widget.autoAccept) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_closed && _stage == _TelegramCallStage.incomingRinging) {
            _acceptIncomingCall();
          }
        });
      }
      _noAnswerTimeoutTimer = Timer(const Duration(seconds: 45), () {
        if (!_closed && _stage == _TelegramCallStage.incomingRinging) {
          _finishCallWithOutcome('missed');
        }
      });
    }
  }

  /// Requests real OS Microphone & Camera permissions and opens local audio/video tracks
  Future<void> _initHardwareMediaAndPermissions() async {
    try {
      if (!_renderersInitialized) {
        await _localRenderer.initialize();
        await _remoteRenderer.initialize();
        _renderersInitialized = true;
      }

      // 1. Request OS runtime permissions for Microphone (and Camera if video call)
      final micStatus = await Permission.microphone.request();
      PermissionStatus? camStatus;
      if (_isVideoEnabled) {
        camStatus = await Permission.camera.request();
      }

      if (!micStatus.isGranted) {
        _showMediaPermissionMessage(
          'Ovozli qo‘ng‘iroq uchun mikrofon ruxsatini bering. Telefon sozlamalarida ilova ruxsatlarini tekshiring.',
        );
        return;
      }

      final wantVideo = _isVideoEnabled && (camStatus?.isGranted ?? false);

      // 2. Capture real device microphone & camera stream via WebRTC
      // Uses a hardware-safe 640x480 / 720p cap so both Android Emulators (Pixel 8 Pro)
      // and physical Samsung Camera2 encoders (S22 Ultra) initialize without native crashes.
      final mediaConstraints = <String, dynamic>{
        'audio': <String, dynamic>{
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': wantVideo
            ? <String, dynamic>{
                'facingMode': _isFrontCamera ? 'user' : 'environment',
                'width': <String, dynamic>{'ideal': 640, 'max': 1280},
                'height': <String, dynamic>{'ideal': 480, 'max': 720},
                'frameRate': <String, dynamic>{'ideal': 24, 'max': 30},
              }
            : false,
      };

      MediaStream stream;
      try {
        stream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
      } catch (error) {
        if (!wantVideo) rethrow;
        debugPrint('Combined audio/video capture failed: $error');
        stream = await navigator.mediaDevices.getUserMedia(
          <String, dynamic>{
            'audio': mediaConstraints['audio'],
            'video': false,
          },
        );
        _isVideoEnabled = false;
        _showMediaPermissionMessage(
          'Kamera ochilmadi. Qo‘ng‘iroq audio rejimida davom etadi.',
        );
      }
      if (_closed) {
        for (final t in stream.getTracks()) {
          t.stop();
        }
        await stream.dispose();
        return;
      }

      _localStream = stream;
      _localRenderer.srcObject = stream;
      for (final t in stream.getAudioTracks()) {
        t.enabled = !_isMuted;
      }

      try {
        if (Platform.isAndroid) {
          await Helper.setAndroidAudioConfiguration(
            AndroidAudioConfiguration.communication,
          );
        }
        await Helper.setSpeakerphoneOn(_isSpeakerOn);
      } catch (e) {
        debugPrint('Audio routing initialization warning (non-fatal): $e');
      }

      unawaited(
        _YanCallForegroundService.start(
          peerName: widget.peerName,
          isVideo: wantVideo,
        ),
      );

      await _ensurePeerConnectionCreated();
      if (mounted && !_closed) setState(() {});
    } catch (error) {
      _showMediaPermissionMessage(
        'Mikrofon yoki kamerani ishga tushirib bo‘lmadi. Ilova ruxsatlari va qurilma sozlamalarini tekshiring.',
      );
      debugPrint('Call media initialization failed: $error');
    }
  }

  void _showMediaPermissionMessage(String message) {
    if (!mounted || _closed) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: YanColors.destructiveRed,
        ),
      );
  }

  Future<List<Map<String, dynamic>>> _resolveIceServers() async {
    final fallbackStun = <Map<String, dynamic>>[
      <String, dynamic>{
        'urls': <String>[
          'stun:stun.l.google.com:19302',
          'stun:stun1.l.google.com:19302',
          'stun:stun.relay.metered.ca:80',
        ],
      },
    ];

    try {
      final accessToken =
          Supabase.instance.client.auth.currentSession?.accessToken.trim() ?? '';
      if (accessToken.isEmpty) return fallbackStun;

      final response = await Supabase.instance.client.functions
          .invoke(
            'get-turn-credentials',
            headers: <String, String>{'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 5));

      final rawData = response.data;
      final dynamic rawList = rawData is Map ? rawData['iceServers'] : rawData;
      if (rawList is List && rawList.isNotEmpty) {
        final resolved = <Map<String, dynamic>>[];
        for (final entry in rawList) {
          if (entry is Map) {
            resolved.add(Map<String, dynamic>.from(entry));
          }
        }
        if (resolved.isNotEmpty) {
          return resolved;
        }
      }
    } catch (error) {
      debugPrint('get-turn-credentials fetch skipped (fallback to STUN): $error');
    }

    return fallbackStun;
  }

  Future<RTCPeerConnection?> _ensurePeerConnectionCreated() async {
    if (_peerConnection != null) return _peerConnection;
    try {
      final iceServers = await _resolveIceServers();
      final config = <String, dynamic>{
        'sdpSemantics': 'unified-plan',
        'iceTransportPolicy': 'all',
        'iceServers': iceServers,
      };

      final pc = await createPeerConnection(config);
      _peerConnection = pc;

      if (_localStream != null) {
        final existingSenders = await pc.getSenders();
        for (final track in _localStream!.getTracks()) {
          final alreadyAdded = existingSenders.any(
            (s) => s.track?.id == track.id,
          );
          if (!alreadyAdded) {
            await pc.addTrack(track, _localStream!);
          }
        }
      }

      pc.onIceCandidate = (RTCIceCandidate candidate) {
        if (candidate.candidate == null || _closed) return;
        _sendSignal(
          'webrtc_ice',
          webrtcData: <String, dynamic>{
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          },
        );
      };

      pc.onTrack = (RTCTrackEvent event) {
        _attachRemoteTrack(event);
      };

      pc.onConnectionState = (RTCPeerConnectionState state) {
        if (_closed) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _peerDisconnectTimer?.cancel();
          _peerDisconnectTimer = null;
          _applyAudioOutputRouting();
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          _finishCallWithOutcome(
            _stage == _TelegramCallStage.connected || _elapsedSeconds > 0
                ? 'completed'
                : 'canceled',
          );
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          _peerDisconnectTimer?.cancel();
          _peerDisconnectTimer = Timer(const Duration(seconds: 3), () {
            if (!_closed) {
              _finishCallWithOutcome(
                _stage == _TelegramCallStage.connected || _elapsedSeconds > 0
                    ? 'completed'
                    : 'canceled',
              );
            }
          });
        }
      };

      return pc;
    } catch (error) {
      debugPrint('Creating RTCPeerConnection failed: $error');
      return null;
    }
  }

  Future<void> _applyAudioOutputRouting() async {
    try {
      if (Platform.isAndroid) {
        await Helper.setAndroidAudioConfiguration(
          AndroidAudioConfiguration.communication,
        );
      }
      await Helper.setSpeakerphoneOn(_isSpeakerOn);
    } catch (e) {
      debugPrint('Audio output routing warning: $e');
    }
  }

  Future<void> _attachRemoteTrack(RTCTrackEvent event) async {
    if (_closed || !mounted) return;
    try {
      event.track.enabled = true;
      if (event.track.kind == 'audio') {
        await _applyAudioOutputRouting();
      }

      if (event.streams.isNotEmpty) {
        final remoteStream = event.streams.first;
        for (final audioTrack in remoteStream.getAudioTracks()) {
          audioTrack.enabled = true;
        }
        for (final videoTrack in remoteStream.getVideoTracks()) {
          videoTrack.enabled = true;
        }
        _remoteStream = remoteStream;
      } else {
        _remoteStream ??= await createLocalMediaStream('remote_stream_${widget.callId}');
        final alreadyHas = _remoteStream!
            .getTracks()
            .any((t) => t.id == event.track.id);
        if (!alreadyHas) {
          await _remoteStream!.addTrack(event.track);
        }
      }

      // Force RTCVideoRenderer to rebind its surface texture when a video track
      // is added mid-call to an existing audio-only MediaStream.
      if (_remoteStream != null) {
        if (event.track.kind == 'video') {
          _remoteRenderer.srcObject = null;
        }
        _remoteRenderer.srcObject = _remoteStream;
      }

      final hasVideo =
          event.track.kind == 'video' ||
          (_remoteStream?.getVideoTracks().isNotEmpty ?? false);
      if (mounted && !_closed) {
        setState(() {
          _hasRemoteVideoTrack = hasVideo;
          if (event.track.kind == 'video') {
            _isPeerVideoEnabled = true;
          }
        });
      }
    } catch (error) {
      debugPrint('Attaching remote call track failed: $error');
    }
  }

  /// Re-syncs all active remote RTCRtpReceiver tracks into `_remoteStream` and
  /// rebinds `_remoteRenderer.srcObject`. Critical for mid-call voice -> video
  /// upgrades where Unified Plan reuses an existing video transceiver without
  /// firing `pc.onTrack` a second time.
  Future<void> _syncRemoteTracksFromReceivers({
    bool forceVideoRebind = false,
  }) async {
    if (_closed || !mounted || _peerConnection == null) return;
    try {
      final receivers = await _peerConnection!.getReceivers();
      final remoteVideoTracks = <MediaStreamTrack>[];
      final remoteAudioTracks = <MediaStreamTrack>[];

      for (final r in receivers) {
        final t = r.track;
        if (t == null) continue;
        if (t.kind == 'video') {
          t.enabled = true;
          remoteVideoTracks.add(t);
        } else if (t.kind == 'audio') {
          t.enabled = true;
          remoteAudioTracks.add(t);
        }
      }

      if (remoteVideoTracks.isEmpty && remoteAudioTracks.isEmpty) return;

      final currentVideoIds =
          _remoteStream?.getVideoTracks().map((t) => t.id).toSet() ??
          <String?>{};
      final missingVideo = remoteVideoTracks.any(
        (t) => !currentVideoIds.contains(t.id),
      );

      if (_remoteStream == null || missingVideo || forceVideoRebind) {
        if (missingVideo || _remoteStream == null) {
          final merged = await createLocalMediaStream(
            'remote_merged_${widget.callId}_${DateTime.now().millisecondsSinceEpoch}',
          );
          for (final t in remoteAudioTracks) {
            await merged.addTrack(t);
          }
          for (final t in remoteVideoTracks) {
            await merged.addTrack(t);
          }
          if (_ownsRemoteStream && _remoteStream != null) {
            try {
              await _remoteStream!.dispose();
            } catch (_) {}
          }
          _remoteStream = merged;
          _ownsRemoteStream = true;
        }

        if (_renderersInitialized && _remoteStream != null) {
          _remoteRenderer.srcObject = null;
          _remoteRenderer.srcObject = _remoteStream;
        }
      }

      if (mounted && !_closed && remoteVideoTracks.isNotEmpty) {
        setState(() {
          _hasRemoteVideoTrack = true;
        });
      }
    } catch (e) {
      debugPrint('Syncing remote WebRTC receiver tracks warning: $e');
    }
  }

  Future<void> _startCallerWebRtcOffer() async {
    if (_webrtcOfferSent || _webrtcOfferInProgress || _closed) return;
    _webrtcOfferInProgress = true;
    try {
      await _mediaInitialization;
      if (_closed) return;
      final pc = await _ensurePeerConnectionCreated();
      if (pc == null) return;
      if (_localStream?.getAudioTracks().isEmpty ?? true) {
        _showMediaPermissionMessage(
          'Mikrofon ruxsati yo‘q. Ovozli qo‘ng‘iroq uchun mikrofon ruxsatini yoqing.',
        );
        return;
      }
      final offer = await pc.createOffer(<String, dynamic>{
        'mandatory': <String, dynamic>{
          'OfferToReceiveAudio': true,
          'OfferToReceiveVideo': true,
        },
      });
      await pc.setLocalDescription(offer);
      _webrtcOfferSent = true;
      _sendSignal(
        'webrtc_offer',
        webrtcData: <String, dynamic>{
          'sdp': offer.sdp,
          'type': offer.type,
        },
      );
    } catch (error) {
      _webrtcOfferSent = false;
      debugPrint('Creating WebRTC offer failed: $error');
      _showMediaPermissionMessage('Ovozli ulanishni boshlashda xatolik yuz berdi.');
    } finally {
      _webrtcOfferInProgress = false;
    }
  }

  Future<void> _handleIncomingWebRtcOffer(Map<String, dynamic> data) async {
    if (_incomingOfferInProgress || _closed) return;
    _incomingOfferInProgress = true;
    try {
      await _mediaInitialization;
      if (_closed) return;
      final sdp = data['sdp']?.toString();
      final type = data['type']?.toString() ?? 'offer';
      if (sdp == null || sdp.isEmpty) return;

      final pc = await _ensurePeerConnectionCreated();
      if (pc == null) return;
      if (_localStream?.getAudioTracks().isEmpty ?? true) {
        _showMediaPermissionMessage(
          'Mikrofon ruxsati yo‘q. Ovozli qo‘ng‘iroq uchun mikrofon ruxsatini yoqing.',
        );
      }

      await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
      _remoteDescriptionSet = true;
      for (final c in _queuedRemoteCandidates) {
        await pc.addCandidate(c);
      }
      _queuedRemoteCandidates.clear();

      try {
        final transceivers = await pc.getTransceivers();
        for (final t in transceivers) {
          if (t.receiver.track?.kind == 'video' ||
              t.sender.track?.kind == 'video') {
            final dir = await t.getDirection();
            if (dir == TransceiverDirection.Inactive) {
              await t.setDirection(
                _isVideoEnabled
                    ? TransceiverDirection.SendRecv
                    : TransceiverDirection.RecvOnly,
              );
            }
          }
        }
      } catch (_) {}

      final answer = await pc.createAnswer(<String, dynamic>{
        'mandatory': <String, dynamic>{
          'OfferToReceiveAudio': true,
          'OfferToReceiveVideo': true,
        },
      });
      await pc.setLocalDescription(answer);
      _sendSignal(
        'webrtc_answer',
        webrtcData: <String, dynamic>{
          'sdp': answer.sdp,
          'type': answer.type,
        },
      );
      await _syncRemoteTracksFromReceivers(forceVideoRebind: true);
    } catch (error) {
      debugPrint('Handling WebRTC offer failed: $error');
      _showMediaPermissionMessage('Ovozli ulanishni o‘rnatib bo‘lmadi.');
    } finally {
      _incomingOfferInProgress = false;
    }
  }

  Future<void> _handleIncomingWebRtcAnswer(Map<String, dynamic> data) async {
    try {
      final sdp = data['sdp']?.toString();
      final type = data['type']?.toString() ?? 'answer';
      if (sdp == null || sdp.isEmpty || _peerConnection == null) return;

      await _peerConnection!.setRemoteDescription(
        RTCSessionDescription(sdp, type),
      );
      _remoteDescriptionSet = true;
      for (final c in _queuedRemoteCandidates) {
        await _peerConnection!.addCandidate(c);
      }
      _queuedRemoteCandidates.clear();
      await _syncRemoteTracksFromReceivers(
        forceVideoRebind: _isPeerVideoEnabled,
      );
    } catch (_) {}
  }

  Future<void> _handleIncomingWebRtcIce(Map<String, dynamic> data) async {
    try {
      final candStr = data['candidate']?.toString();
      if (candStr == null || candStr.isEmpty) return;
      final candidate = RTCIceCandidate(
        candStr,
        data['sdpMid']?.toString(),
        (data['sdpMLineIndex'] as num?)?.toInt(),
      );
      if (_peerConnection != null && _remoteDescriptionSet) {
        await _peerConnection!.addCandidate(candidate);
      } else {
        _queuedRemoteCandidates.add(candidate);
      }
    } catch (_) {}
  }

  List<String> _deriveVerificationEmojis(String seed) {
    var hash = 0x811C9DC5;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return List<String>.generate(4, (i) {
      final idx = ((hash >> (i * 4)) + i * 7) % _emojiPool.length;
      return _emojiPool[idx.abs()];
    });
  }

  void _startRingtoneAndVibrationLoop() {
    _ringtoneLoopTimer = Timer.periodic(
      const Duration(milliseconds: 2400),
      (_) {
        if (_closed ||
            (_stage != _TelegramCallStage.incomingRinging &&
                _stage != _TelegramCallStage.outgoingCalling &&
                _stage != _TelegramCallStage.outgoingRinging)) {
          _ringtoneLoopTimer?.cancel();
          return;
        }
        _triggerRingPulse();
      },
    );
  }

  Future<void> _triggerRingPulse() async {
    try {
      if (_stage == _TelegramCallStage.incomingRinging) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.selectionClick();
      }
    } catch (_) {}
  }

  void _sendSignal(String action, {Map<String, dynamic>? webrtcData}) {
    final myInitials = widget.myUserName.trim().isNotEmpty
        ? widget.myUserName.trim()[0].toUpperCase()
        : 'Y';
    _YanGlobalCallCenter.instance.dispatchCallSignal(
      callId: widget.callId,
      action: action,
      callerId: widget.isCaller ? widget.myUserId : widget.peerId,
      callerName: widget.isCaller ? widget.myUserName : widget.peerName,
      callerInitials: widget.isCaller ? myInitials : widget.peerInitials,
      calleeId: widget.isCaller ? widget.peerId : widget.myUserId,
      calleeName: widget.isCaller ? widget.peerName : widget.myUserName,
      roomKey: widget.roomKey,
      isVideo: _isVideoEnabled,
      durationSeconds: _elapsedSeconds,
      isMuted: _isMuted,
      webrtcData: webrtcData,
      roomChannel: widget.roomChannel,
      targetPeerId: widget.peerId,
      consultationId: widget.consultationId,
      consultationDeadlineAt: widget.consultationDeadlineAt,
    );
  }

  void _onGlobalCallSignal() {
    final sig = _YanGlobalCallCenter.instance.latestSignalNotifier.value;
    if (sig == null || _closed) return;
    final sigCallId = sig['call_id']?.toString() ?? '';
    if (sigCallId != widget.callId) return;

    final action = sig['action']?.toString() ?? '';
    final rawWebrtc = sig['webrtc'];
    final webrtcMap = rawWebrtc is Map
        ? Map<String, dynamic>.from(rawWebrtc)
        : null;

    final signalTimestamp = sig['timestamp']?.toString();
    if (signalTimestamp != null &&
        (action.startsWith('webrtc_') || action == 'accept')) {
      final signalKey = '$action|$signalTimestamp';
      if (!_handledWebRtcSignals.add(signalKey)) return;
      if (_handledWebRtcSignals.length > 256) {
        _handledWebRtcSignals.remove(_handledWebRtcSignals.first);
      }
    }

    if (action == 'ringing' &&
        widget.isCaller &&
        _stage == _TelegramCallStage.outgoingCalling) {
      if (mounted) {
        setState(() => _stage = _TelegramCallStage.outgoingRinging);
      }
    } else if (action == 'accept') {
      if (_stage != _TelegramCallStage.connected) {
        _transitionToConnected();
      }
      if (widget.isCaller) {
        _startCallerWebRtcOffer();
      }
    } else if (action == 'webrtc_offer' && webrtcMap != null) {
      _handleIncomingWebRtcOffer(webrtcMap);
    } else if (action == 'webrtc_answer' && webrtcMap != null) {
      _handleIncomingWebRtcAnswer(webrtcMap);
    } else if (action == 'webrtc_ice' && webrtcMap != null) {
      _handleIncomingWebRtcIce(webrtcMap);
    } else if (action == 'decline') {
      _finishCallWithOutcome('declined');
    } else if (action == 'cancel') {
      _finishCallWithOutcome('canceled');
    } else if (action == 'hangup') {
      final remoteDur = (sig['duration'] as num?)?.toInt() ?? _elapsedSeconds;
      if (remoteDur > _elapsedSeconds) {
        _elapsedSeconds = remoteDur;
      }
      _finishCallWithOutcome(
        _stage == _TelegramCallStage.connected || _elapsedSeconds > 0
            ? 'completed'
            : 'canceled',
      );
    } else if (action == 'media_state') {
      final peerVideoOn = sig['call_type'] == 'video';
      if (mounted) {
        setState(() {
          _isPeerVideoEnabled = peerVideoOn;
          _isPeerMuted = sig['is_muted'] == true;
        });
      }
      if (peerVideoOn) {
        unawaited(_syncRemoteTracksFromReceivers(forceVideoRebind: true));
      }
    }
  }

  Future<void> _acceptIncomingCall() async {
    HapticFeedback.mediumImpact();
    await _mediaInitialization;
    if (_closed) return;
    await _ensurePeerConnectionCreated();
    _sendSignal('accept');
    _transitionToConnected();
  }

  void _declineIncomingCall() {
    HapticFeedback.heavyImpact();
    _sendSignal('decline');
    _finishCallWithOutcome('declined');
  }

  void _transitionToConnected() {
    _ringtoneLoopTimer?.cancel();
    _noAnswerTimeoutTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _stage = _TelegramCallStage.connected;
    });
    _callClockTimer?.cancel();
    _callClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_closed || !mounted) return;
      final deadline = widget.consultationDeadlineAt;
      if (deadline != null && !DateTime.now().isBefore(deadline)) {
        if (widget.consultationId != null) {
          ConsultationRepository.instance.markStatus(
            widget.consultationId!,
            'completed',
          );
        }
        _sendSignal('hangup');
        _finishCallWithOutcome('completed');
        return;
      }
      setState(() => _elapsedSeconds++);
    });
  }

  Future<void> _toggleMicrophoneMute() async {
    HapticFeedback.selectionClick();
    await _mediaInitialization;
    if (_closed) return;

    if (_localStream?.getAudioTracks().isEmpty ?? true) {
      final permission = await Permission.microphone.request();
      if (!permission.isGranted) {
        _showMediaPermissionMessage(
          'Ovozli qo‘ng‘iroq uchun mikrofon ruxsatini yoqing.',
        );
        return;
      }

      try {
        final audioStream = await navigator.mediaDevices.getUserMedia(
          <String, dynamic>{
            'audio': <String, dynamic>{
              'echoCancellation': true,
              'noiseSuppression': true,
              'autoGainControl': true,
            },
            'video': false,
          },
        );
        final audioTrack = audioStream.getAudioTracks().firstOrNull;
        if (audioTrack == null) {
          await audioStream.dispose();
          _showMediaPermissionMessage('Mikrofon trekini ochib bo‘lmadi.');
          return;
        }

        final localStream = _localStream;
        if (localStream == null) {
          _localStream = audioStream;
          _localRenderer.srcObject = audioStream;
        } else {
          await localStream.addTrack(audioTrack);
        }
        audioTrack.enabled = true;
        _isMuted = false;

        final existingPeerConnection = _peerConnection;
        if (existingPeerConnection == null) {
          await _ensurePeerConnectionCreated();
        } else {
          final senders = await existingPeerConnection.getSenders();
          final audioSender = senders
              .where((s) => s.track?.kind == 'audio')
              .firstOrNull;
          if (audioSender != null) {
            await audioSender.replaceTrack(audioTrack);
          } else {
            await existingPeerConnection.addTrack(audioTrack, _localStream!);
          }
        }

        if (_stage == _TelegramCallStage.connected) {
          _webrtcOfferSent = false;
          await _startCallerWebRtcOffer();
        }
        if (mounted && !_closed) setState(() {});
        _sendSignal('media_state');
        return;
      } catch (error) {
        debugPrint('Opening call microphone failed: $error');
        _showMediaPermissionMessage('Mikrofonni ochib bo‘lmadi.');
        return;
      }
    }

    final nextMute = !_isMuted;
    setState(() => _isMuted = nextMute);
    final tracks = _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[];
    for (final t in tracks) {
      t.enabled = !nextMute;
    }
    _sendSignal('media_state');
  }

  Future<void> _toggleVideoStream() async {
    HapticFeedback.selectionClick();
    await _mediaInitialization;
    if (_closed) return;

    final nextVideo = !_isVideoEnabled;
    if (nextVideo) {
      final camStatus = await Permission.camera.request();
      if (!camStatus.isGranted) {
        _showMediaPermissionMessage(
          'Video qo‘ng‘iroq uchun kamera ruxsatini bering.',
        );
        return;
      }
      final existingVideoTracks =
          _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
      if (existingVideoTracks.isNotEmpty) {
        for (final t in existingVideoTracks) {
          t.enabled = true;
        }
      } else {
        try {
          final camStream = await navigator.mediaDevices.getUserMedia(
            <String, dynamic>{
              'audio': false,
              'video': <String, dynamic>{
                'facingMode': _isFrontCamera ? 'user' : 'environment',
                'width': <String, dynamic>{'ideal': 640, 'max': 1280},
                'height': <String, dynamic>{'ideal': 480, 'max': 720},
                'frameRate': <String, dynamic>{'ideal': 24, 'max': 30},
              },
            },
          );
          final videoTrack = camStream.getVideoTracks().firstOrNull;
          if (videoTrack != null) {
            videoTrack.enabled = true;
            if (_localStream == null) {
              _localStream = camStream;
            } else {
              await _localStream!.addTrack(videoTrack);
            }
            _localRenderer.srcObject = null;
            _localRenderer.srcObject = _localStream;

            if (mounted && !_closed) {
              setState(() => _isVideoEnabled = true);
            }

            if (_peerConnection != null && _localStream != null) {
              bool attachedViaTransceiver = false;
              try {
                final transceivers = await _peerConnection!.getTransceivers();
                for (final t in transceivers) {
                  if (t.receiver.track?.kind == 'video' ||
                      t.sender.track?.kind == 'video') {
                    await t.setDirection(TransceiverDirection.SendRecv);
                    await t.sender.replaceTrack(videoTrack);
                    attachedViaTransceiver = true;
                    break;
                  }
                }
              } catch (_) {}

              if (!attachedViaTransceiver) {
                final senders = await _peerConnection!.getSenders();
                final videoSender = senders
                    .where((s) => s.track?.kind == 'video')
                    .firstOrNull;
                if (videoSender != null) {
                  await videoSender.replaceTrack(videoTrack);
                } else {
                  await _peerConnection!.addTrack(videoTrack, _localStream!);
                }
              }
              _webrtcOfferSent = false;
              await _startCallerWebRtcOffer();
            }
          }
        } catch (error) {
          debugPrint('Opening call camera failed: $error');
          _showMediaPermissionMessage(
            'Kamerani ochib bo‘lmadi. Kamera ruxsati va boshqa ilovalar kameradan foydalanmayotganini tekshiring.',
          );
          return;
        }
      }
    } else {
      final existingVideoTracks =
          _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
      for (final t in existingVideoTracks) {
        t.enabled = false;
      }
    }
    if (mounted && !_closed) {
      setState(() => _isVideoEnabled = nextVideo);
    }
    unawaited(
      _YanCallForegroundService.start(
        peerName: widget.peerName,
        isVideo: nextVideo,
      ),
    );
    _sendSignal('media_state');
  }

  Future<void> _toggleSpeakerphone() async {
    HapticFeedback.selectionClick();
    final nextSpeaker = !_isSpeakerOn;
    setState(() => _isSpeakerOn = nextSpeaker);
    try {
      await Helper.setSpeakerphoneOn(nextSpeaker);
    } catch (_) {}
  }

  Future<void> _switchCameraDirection() async {
    HapticFeedback.selectionClick();
    setState(() => _isFrontCamera = !_isFrontCamera);
    try {
      final videoTrack = _localStream?.getVideoTracks().firstOrNull;
      if (videoTrack != null) {
        await Helper.switchCamera(videoTrack);
      }
    } catch (_) {}
  }

  void _hangupOrCancelCall() {
    HapticFeedback.mediumImpact();
    if (_stage == _TelegramCallStage.connected) {
      _sendSignal('hangup');
      _finishCallWithOutcome('completed');
    } else if (widget.isCaller) {
      _sendSignal('cancel');
      _finishCallWithOutcome('canceled');
    } else {
      _sendSignal('decline');
      _finishCallWithOutcome('declined');
    }
  }

  Future<void> _cleanupWebRtcResources({bool disposeRenderers = false}) async {
    if (_cleaningUp && !disposeRenderers) return;
    _cleaningUp = true;
    try {
      _localRenderer.srcObject = null;
      _remoteRenderer.srcObject = null;
    } catch (_) {}
    try {
      final stream = _localStream;
      _localStream = null;
      if (stream != null) {
        for (final t in stream.getTracks()) {
          t.stop();
        }
        await stream.dispose();
      }
    } catch (_) {}
    try {
      final remoteStream = _remoteStream;
      _remoteStream = null;
      if (_ownsRemoteStream && remoteStream != null) {
        await remoteStream.dispose();
      }
      _ownsRemoteStream = false;
    } catch (_) {}
    try {
      final pc = _peerConnection;
      _peerConnection = null;
      await pc?.close();
      await pc?.dispose();
    } catch (_) {}
    if (disposeRenderers && _renderersInitialized) {
      _renderersInitialized = false;
      try {
        await _localRenderer.dispose();
        await _remoteRenderer.dispose();
      } catch (_) {}
    }
  }

  void _finishCallWithOutcome(String status) {
    if (_closed) return;
    _closed = true;
    _ringtoneLoopTimer?.cancel();
    _noAnswerTimeoutTimer?.cancel();
    _callClockTimer?.cancel();
    _peerDisconnectTimer?.cancel();
    unawaited(_YanCallForegroundService.stop());
    _YanGlobalCallCenter.instance.clearActiveCall(widget.callId);
    _cleanupWebRtcResources(disposeRenderers: false);

    if (!mounted) return;
    Navigator.of(context).pop(
      _TelegramCallOutcome(
        callId: widget.callId,
        status: status,
        durationSeconds: _elapsedSeconds,
        wasVideo: _isVideoEnabled,
      ),
    );
  }

  @override
  void dispose() {
    _closed = true;
    _ringtoneLoopTimer?.cancel();
    _noAnswerTimeoutTimer?.cancel();
    _callClockTimer?.cancel();
    _peerDisconnectTimer?.cancel();
    _YanGlobalCallCenter.instance.latestSignalNotifier.removeListener(
      _onGlobalCallSignal,
    );
    unawaited(_YanCallForegroundService.stop());
    _YanGlobalCallCenter.instance.clearActiveCall(widget.callId);
    _cleanupWebRtcResources(disposeRenderers: true);
    _pulseController.dispose();
    super.dispose();
  }

  String get _formattedDuration {
    final deadline = widget.consultationDeadlineAt;
    if (deadline != null) {
      final remaining = deadline.difference(DateTime.now());
      return '⏱ ${ConsultationSlotMath.formatCountdown(remaining)} qoldi';
    }
    final mins = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String get _statusHeadline {
    switch (_stage) {
      case _TelegramCallStage.outgoingCalling:
        return 'Ulanmoqda...';
      case _TelegramCallStage.outgoingRinging:
        return 'Chaqirilmoqda... (Telefon jiringlamoqda)';
      case _TelegramCallStage.incomingRinging:
        return _isVideoEnabled
            ? 'Kiruvchi video qo‘ng‘iroq...'
            : 'Kiruvchi ovozli qo‘ng‘iroq...';
      case _TelegramCallStage.connected:
        return _formattedDuration;
      case _TelegramCallStage.ended:
        return 'Qo‘ng‘iroq yakunlandi';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRinging = _stage == _TelegramCallStage.incomingRinging ||
        _stage == _TelegramCallStage.outgoingCalling ||
        _stage == _TelegramCallStage.outgoingRinging;
    final showFullRemoteVideo = !_closed &&
        _stage == _TelegramCallStage.connected &&
        _isPeerVideoEnabled &&
        _hasRemoteVideoTrack &&
        _renderersInitialized &&
        _remoteRenderer.srcObject != null;

    return Scaffold(
      backgroundColor: const Color(0xFF0A1931),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color(0xFF0A1931),
              Color(0xFF102B57),
              Color(0xFF0D2346),
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // 0. Full-Screen Live Remote Video Feed when Peer Video is Active
              if (showFullRemoteVideo)
                Positioned.fill(
                  child: RTCVideoView(
                    _remoteRenderer,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),

              // 1. Top bar: E2EE Verification Emojis + Signal Strength
              Positioned(
                top: 14,
                left: 16,
                right: 16,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.32),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.lock_rounded,
                            size: 13,
                            color: YanColors.successGreen,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Himoyalangan aloqa',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: 6),
                          Icon(
                            Icons.signal_cellular_alt_rounded,
                            size: 14,
                            color: YanColors.successGreen,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.32),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _e2eeEmojis
                            .map(
                              (e) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2.5,
                                ),
                                child: Text(
                                  e,
                                  style: const TextStyle(fontSize: 13.5),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Center Avatar + Animated Ripple Rings + Peer Name + Live Status / Timer
              // (Shown when in audio mode or ringing; compact top badge when remote video is fullscreen)
              if (!showFullRemoteVideo)
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: 190,
                      height: 190,
                      child: AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          final pulse = _pulseController.value;
                          return Stack(
                            alignment: Alignment.center,
                            children: <Widget>[
                              if (isRinging) ...<Widget>[
                                Container(
                                  width: 132 + (pulse * 52),
                                  height: 132 + (pulse * 52),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: (_stage ==
                                                _TelegramCallStage.incomingRinging
                                            ? YanColors.successGreen
                                            : YanColors.primaryBlue)
                                        .withValues(alpha: (1 - pulse) * 0.24),
                                  ),
                                ),
                                Container(
                                  width: 124 + (pulse * 28),
                                  height: 124 + (pulse * 28),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: (_stage ==
                                                _TelegramCallStage.incomingRinging
                                            ? YanColors.successGreen
                                            : YanColors.primaryBlue)
                                        .withValues(alpha: (1 - pulse) * 0.36),
                                  ),
                                ),
                              ],
                              child!,
                            ],
                          );
                        },
                        child: Container(
                          width: 122,
                          height: 122,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: YanColors.primaryBlue,
                            border: Border.all(
                              color: _stage == _TelegramCallStage.connected
                                  ? YanColors.successGreen
                                  : Colors.white,
                              width: 3,
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: YanColors.primaryBlue.withValues(
                                  alpha: 0.45,
                                ),
                                blurRadius: 28,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            widget.peerInitials,
                            style: const TextStyle(
                              fontSize: 42,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        widget.peerName,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.peerSubtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: _stage == _TelegramCallStage.connected
                            ? YanColors.successGreen.withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _statusHeadline,
                        style: TextStyle(
                          fontSize: _stage == _TelegramCallStage.connected
                              ? 19
                              : 14,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                          color: _stage == _TelegramCallStage.connected
                              ? YanColors.successGreen
                              : Colors.white,
                        ),
                      ),
                    ),
                    if (_isPeerMuted && _stage == _TelegramCallStage.connected) ...<Widget>[
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          const Icon(
                            Icons.mic_off_rounded,
                            size: 15,
                            color: Color(0xFFFFB4AB),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${widget.peerName} mikrofoni o‘chiq',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFFFB4AB),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                )
              else
                Positioned(
                  top: 62,
                  left: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.peerName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _statusHeadline,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: YanColors.successGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // 3. Picture-in-Picture Local Camera Preview (Real Live Camera Feed via RTCVideoView!)
              if (!_closed && _isVideoEnabled && _renderersInitialized)
                Positioned(
                  right: 16,
                  top: 64,
                  child: GestureDetector(
                    onTap: _switchCameraDirection,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 112,
                        height: 162,
                        decoration: BoxDecoration(
                          color: const Color(0xFF071326),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white, width: 1.8),
                        ),
                        child: _localRenderer.srcObject != null
                            ? RTCVideoView(
                                _localRenderer,
                                mirror: _isFrontCamera,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitCover,
                              )
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  const Icon(
                                    Icons.videocam_rounded,
                                    color: YanColors.cyanAccent,
                                    size: 28,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _isFrontCamera
                                        ? 'Old kamera'
                                        : 'Orqa kamera',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),

              // 4. Bottom Controls
              Positioned(
                left: 20,
                right: 20,
                bottom: 26,
                child: _stage == _TelegramCallStage.incomingRinging
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 18,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.38),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: <Widget>[
                            GestureDetector(
                              onTap: _declineIncomingCall,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Container(
                                    width: 66,
                                    height: 66,
                                    decoration: const BoxDecoration(
                                      color: YanColors.destructiveRed,
                                      shape: BoxShape.circle,
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: Color(0x66D92D20),
                                          blurRadius: 18,
                                          offset: Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.call_end_rounded,
                                      color: Colors.white,
                                      size: 30,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Rad etish',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: _acceptIncomingCall,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Container(
                                    width: 66,
                                    height: 66,
                                    decoration: const BoxDecoration(
                                      color: YanColors.successGreen,
                                      shape: BoxShape.circle,
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: Color(0x6610C995),
                                          blurRadius: 18,
                                          offset: Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      _isVideoEnabled
                                          ? Icons.videocam_rounded
                                          : Icons.call_rounded,
                                      color: Colors.white,
                                      size: 30,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Javob berish',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.38),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: <Widget>[
                            _CallControlButton(
                              icon: _isMuted
                                  ? Icons.mic_off_rounded
                                  : Icons.mic_rounded,
                              label: _isMuted ? 'O‘chiq' : 'Mikrofon',
                              active: !_isMuted,
                              onTap: _toggleMicrophoneMute,
                            ),
                            _CallControlButton(
                              icon: _isVideoEnabled
                                  ? Icons.videocam_rounded
                                  : Icons.videocam_off_rounded,
                              label: _isVideoEnabled ? 'Video' : 'Audio',
                              active: _isVideoEnabled,
                              onTap: _toggleVideoStream,
                            ),
                            _CallControlButton(
                              icon: _isSpeakerOn
                                  ? Icons.volume_up_rounded
                                  : Icons.volume_down_rounded,
                              label: _isSpeakerOn ? 'Karnay' : 'Quloqchin',
                              active: _isSpeakerOn,
                              onTap: _toggleSpeakerphone,
                            ),
                            if (_isVideoEnabled)
                              _CallControlButton(
                                icon: Icons.cameraswitch_rounded,
                                label: 'Kamera',
                                active: true,
                                onTap: _switchCameraDirection,
                              ),
                            GestureDetector(
                              onTap: _hangupOrCancelCall,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Container(
                                    width: 54,
                                    height: 54,
                                    decoration: const BoxDecoration(
                                      color: YanColors.destructiveRed,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.call_end_rounded,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  const Text(
                                    'Yakunlash',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _CallControlButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: active
                  ? YanColors.primaryBlue
                  : Colors.white.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _AttachmentOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: YanColors.lightBlue,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: YanColors.primaryBlue, size: 21),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          color: YanColors.primaryNavy,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 11.5, color: YanColors.mutedText),
      ),
    );
  }
}

// ============================================================================
// ARIZALARIM ROLE VIEW — SHOWS #ariza DELIVERIES FROM ADVOCATE + 30-MIN ORDERS
// ============================================================================
class _PetitionCatalogEntry {
  final String title;
  final String subtitle;
  final String category;
  final String turnaroundTime;
  final int standardPriceUzs;

  const _PetitionCatalogEntry({
    required this.title,
    required this.subtitle,
    required this.category,
    required this.turnaroundTime,
    required this.standardPriceUzs,
  });
}

class _ArizalarimRoleView extends StatefulWidget {
  final UserProfileData profile;

  const _ArizalarimRoleView({super.key, required this.profile});

  @override
  State<_ArizalarimRoleView> createState() => _ArizalarimRoleViewState();
}

class _ArizalarimRoleViewState extends State<_ArizalarimRoleView> {
  Timer? _countdownTimer;

  static const List<_PetitionCatalogEntry> _templates = <_PetitionCatalogEntry>[
    _PetitionCatalogEntry(
      title: 'Aliment undirish haqida sud buyrug‘i arizasi',
      subtitle: 'Voyaga yetmagan farzandlar ta’minoti uchun rasmiy sud arizasi',
      category: 'Oila huquqi',
      turnaroundTime: '~5 daqiqa (DOCX)',
      standardPriceUzs: 90000,
    ),
    _PetitionCatalogEntry(
      title: 'Nikohdan ajratish to‘g‘risida da’vo arizasi',
      subtitle: 'Fuqarolik ishlari bo‘yicha sudga topshiriladigan da’vo arizasi',
      category: 'Oila huquqi',
      turnaroundTime: '~10 daqiqa (DOCX)',
      standardPriceUzs: 120000,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _YanE2eeCryptoEngine.syncArizaOrdersLedger();
    GeneratedDocumentRepository.instance.reload();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  String _formatDocDate(DateTime dt) {
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    return '$dd.$mm.${local.year} • $hh:$mi';
  }

  Future<void> _openGeneratedDoc(GeneratedDocument doc) async {
    try {
      final file = File(doc.path);
      if (!await file.exists()) {
        await GeneratedDocumentRepository.instance.reload();
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('Hujjat fayli topilmadi.')),
            );
        }
        return;
      }
      final result = await OpenFilex.open(doc.path);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'DOCX faylni ochish uchun ilova topilmadi. "Ulashish" tugmasi orqali yuborishingiz mumkin.',
              ),
            ),
          );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Hujjatni ochib bo‘lmadi.')),
          );
      }
    }
  }

  Future<void> _shareGeneratedDoc(GeneratedDocument doc) async {
    try {
      final file = File(doc.path);
      if (!await file.exists()) {
        await GeneratedDocumentRepository.instance.reload();
        return;
      }
      await Share.shareXFiles(<XFile>[XFile(doc.path)], text: doc.title);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Hujjatni ulashib bo‘lmadi.')),
          );
      }
    }
  }

  Future<void> _confirmDeleteGeneratedDoc(GeneratedDocument doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: YanColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Hujjatni o‘chirish',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: YanColors.primaryNavy,
          ),
        ),
        content: Text(
          '“${doc.title}” hujjatini qurilmadan o‘chirmoqchimisiz?',
          style: const TextStyle(fontSize: 13.5, color: YanColors.mutedText),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Bekor qilish'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('O‘chirish'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await GeneratedDocumentRepository.instance.deleteFile(doc.path);
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _openActualArizaFile(ArizaOrderItem item) async {
    final parsed = _ArizaFileDeliveryMeta.tryParse(
      item.completedAttachmentMeta,
      item.completedArizaText ?? '',
    );

    if (parsed == null) {
      _showReadyArizaDialog(item);
      return;
    }

    // 1. Try opening local file directly if present on phone
    if (parsed.localPath.isNotEmpty) {
      final localFile = File(parsed.localPath);
      if (await localFile.exists()) {
        await OpenFilex.open(localFile.path);
        return;
      }
    }

    // 2. Otherwise download original file from Supabase Storage and open it with OpenFilex
    final targetPath = parsed.storagePath.isNotEmpty
        ? parsed.storagePath
        : parsed.watermarkedStoragePath;
    if (targetPath.isEmpty) {
      _showReadyArizaDialog(item);
      return;
    }

    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Ariza hujjati yuklab olinmoqda...'),
            duration: Duration(seconds: 2),
          ),
        );
    }

    Uint8List? bytes;
    final primaryBucket = parsed.storageBucket.isNotEmpty
        ? parsed.storageBucket
        : 'advocate_licenses';
    final fallbackBucket =
        primaryBucket == 'chat_media' ? 'advocate_licenses' : 'chat_media';

    for (final bucket in <String>[primaryBucket, fallbackBucket]) {
      try {
        bytes = await Supabase.instance.client.storage
            .from(bucket)
            .download(targetPath);
        if (bytes.isNotEmpty) break;
      } catch (_) {}
    }

    if (bytes == null || bytes.isEmpty) {
      if (mounted) _showReadyArizaDialog(item);
      return;
    }

    try {
      final dir = await getTemporaryDirectory();
      final safeName = (parsed.fileName.isNotEmpty
              ? parsed.fileName
              : '${item.id}.pdf')
          .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final outFile = File('${dir.path}${Platform.pathSeparator}$safeName');
      await outFile.writeAsBytes(bytes, flush: true);
      await OpenFilex.open(outFile.path);
    } catch (_) {
      if (mounted) _showReadyArizaDialog(item);
    }
  }

  void _showReadyArizaDialog(ArizaOrderItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: YanColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: YanColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: YanColors.successGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'RASMIY TASDIQLANGAN HUJJAT',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0A936B),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                item.subjectTitle,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: YanColors.primaryNavy,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Advokat: ${item.advocateName} • Buyurtma: ${item.id}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: YanColors.mutedText,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: YanColors.lightBlue,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: YanColors.border),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    item.completedArizaText ?? item.detailedStatement,
                    style: const TextStyle(
                      fontSize: 13.2,
                      fontWeight: FontWeight.w600,
                      color: YanColors.primaryNavy,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SolidSecondaryButton(
                      label: 'Nusxa olish',
                      icon: Icons.copy_rounded,
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(
                            text:
                                item.completedArizaText ??
                                item.detailedStatement,
                          ),
                        );
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Ariza matni nusxalandi!'),
                            backgroundColor: YanColors.primaryNavy,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SolidPrimaryButton(
                      label: 'Yopish',
                      icon: Icons.check_rounded,
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final now = DateTime.now();

    return ValueListenableBuilder<List<ArizaOrderItem>>(
      valueListenable: YanRoleDataCatalog.arizaOrders,
      builder: (context, orders, _) {
        final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
        final profileId = profile.clientId;
        final myOrders = orders.where((o) {
          return (authId.isNotEmpty &&
                  YanRoleDataCatalog.isSameParticipant(o.clientId, authId)) ||
              (profileId.isNotEmpty &&
                  YanRoleDataCatalog.isSameParticipant(o.clientId, profileId));
        }).toList(growable: false);
        final readyOrders = myOrders
            .where((o) => o.isEffectivelyCompleted(now))
            .toList();
        final activeOrders = myOrders
            .where((o) => !o.isEffectivelyCompleted(now))
            .toList();

        return ValueListenableBuilder<List<GeneratedDocument>>(
          valueListenable: GeneratedDocumentRepository.instance.documents,
          builder: (context, generatedDocs, _) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 115),
              children: <Widget>[
                // 0. Self-generated DOCX Ariza documents (from claim wizards)
                if (generatedDocs.isNotEmpty) ...<Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(
                        Icons.description_rounded,
                        size: 19,
                        color: YanColors.primaryBlue,
                      ),
                      const SizedBox(width: 7),
                      const Expanded(
                        child: Text(
                          'Tayyorlangan ariza hujjatlari (DOCX)',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w900,
                            color: YanColors.primaryNavy,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: YanColors.lightBlue,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${generatedDocs.length} ta',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: YanColors.primaryBlue,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...generatedDocs.map((doc) {
                    final fileName = doc.path.split(Platform.pathSeparator).last;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: YanColors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: YanColors.border),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Color(0x0A102B50),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'DOCX • TAYYOR',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                _formatDocDate(doc.createdAt),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: YanColors.mutedText,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: YanColors.lightBlue,
                                  borderRadius: BorderRadius.circular(13),
                                ),
                                child: const Icon(
                                  Icons.article_rounded,
                                  color: YanColors.primaryBlue,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      doc.title,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: YanColors.primaryNavy,
                                        height: 1.25,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: YanColors.mutedText,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () => _openGeneratedDoc(doc),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: YanColors.primaryBlue,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.open_in_new_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Ochish',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () => _shareGeneratedDoc(doc),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: YanColors.lightBlue,
                                  foregroundColor: YanColors.primaryBlue,
                                  side: BorderSide(
                                    color: YanColors.primaryBlue.withValues(
                                      alpha: 0.22,
                                    ),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                    vertical: 11,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                ),
                                icon: const Icon(Icons.share_rounded, size: 16),
                                label: const Text(
                                  'Ulashish',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: () => _confirmDeleteGeneratedDoc(doc),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF2F2),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Color(0xFFDC2626),
                                    size: 19,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 10),
                ],

                // 1. Completed #ariza section from Advocate
            if (readyOrders.isNotEmpty) ...<Widget>[
              const Row(
                children: <Widget>[
                  Icon(
                    Icons.verified_rounded,
                    size: 19,
                    color: YanColors.successGreen,
                  ),
                  SizedBox(width: 7),
                  Text(
                    'Advokatdan kelgan tayyor arizalar (#ariza)',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w900,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...readyOrders.map((item) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: YanColors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: YanColors.successGreen.withValues(alpha: 0.55),
                      width: 1.4,
                    ),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x1210C995),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: YanColors.successGreen.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'TAYYOR • #ARIZA TOPSHIRILDI',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0A936B),
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            item.id,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: YanColors.mutedText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        item.subjectTitle,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Advokat: ${item.advocateName}',
                        style: const TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w700,
                          color: YanColors.primaryBlue,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.completedArizaText ?? item.detailedStatement,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: YanColors.mutedText,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          const Icon(
                            Icons.lock_rounded,
                            size: 13,
                            color: YanColors.successGreen,
                          ),
                          const SizedBox(width: 4),
                          const Expanded(
                            child: Text(
                              'Himoyalangan aloqa',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: YanColors.successGreen,
                              ),
                            ),
                          ),
                          _CardPillButton(
                            label: 'Arizani ochish',
                            isPrimary: true,
                            onTap: () => _openActualArizaFile(item),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 8),
            ],

            // 2. Active in-progress 30-minute Ariza orders
            if (activeOrders.isNotEmpty) ...<Widget>[
              const Row(
                children: <Widget>[
                  Icon(
                    Icons.timer_rounded,
                    size: 19,
                    color: YanColors.primaryBlue,
                  ),
                  SizedBox(width: 7),
                  Text(
                    'Tayyorlanayotgan arizalar (30 daqiqa muddat)',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w900,
                      color: YanColors.primaryNavy,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...activeOrders.map((item) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: YanColors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: YanColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: YanColors.lightBlue,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '⏳ ${item.formatCountdown(now)}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                color: YanColors.primaryBlue,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            item.id,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: YanColors.mutedText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text(
                        item.subjectTitle,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Mas’ul advokat: ${item.advocateName}',
                        style: const TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w700,
                          color: YanColors.primaryBlue,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.detailedStatement,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.3,
                          color: YanColors.mutedText,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 8),
            ],

                if (generatedDocs.isEmpty && readyOrders.isEmpty && activeOrders.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: YanColors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: YanColors.border),
                    ),
                    child: const Column(
                      children: <Widget>[
                        Icon(
                          CupertinoIcons.doc_text_fill,
                          size: 40,
                          color: YanColors.primaryBlue,
                        ),
                        SizedBox(height: 10),
                        Text(
                          'Hozircha tayyor arizalar yo‘q',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: YanColors.primaryNavy,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Siz yaratgan DOCX arizalar hamda advokat yuborgan rasmiy hujjatlar shu yerda avtomatik saqlanadi.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: YanColors.mutedText,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _MonochromaticSegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _MonochromaticSegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? YanColors.primaryBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : YanColors.primaryNavy,
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// ADVOKAT HOME, CONTRACTS & CLIENTS VIEWS (WITH 30-MIN REAL-TIME ARIZA CATEGORY)
// ============================================================================
class _AdvokatHomeRoleView extends StatelessWidget {
  final UserProfileData profile;
  final VoidCallback onOpenContracts;
  final VoidCallback onOpenClients;

  const _AdvokatHomeRoleView({
    super.key,
    required this.profile,
    required this.onOpenContracts,
    required this.onOpenClients,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 115),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: YanColors.white,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: YanColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: YanColors.lightBlue,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'RASMIY ADVOKAT KABINETI',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: YanColors.primaryBlue,
                      ),
                    ),
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.verified_user_rounded,
                    color: YanColors.successGreen,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                profile.displayName,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  color: YanColors.primaryNavy,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Litsenziya: ${profile.lawyerLicenseNumber} • ${profile.lawyerSpecialization}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: YanColors.mutedText,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SolidSecondaryButton(
                      label: 'Shartnomalarim',
                      icon: Icons.assignment_turned_in_rounded,
                      onPressed: onOpenContracts,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SolidPrimaryButton(
                      label: 'Mijozlar va Ariza',
                      icon: Icons.people_alt_rounded,
                      onPressed: onOpenClients,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // ADVOCATE CALENDAR YACHEYKA CARD (Track & Control Availability + Upcoming Consultations)
        ValueListenableBuilder<List<ConsultationBooking>>(
          valueListenable: ConsultationRepository.instance.consultations,
          builder: (context, allBookings, _) {
            return ValueListenableBuilder<List<AdvocateBlockedSlot>>(
              valueListenable: ConsultationRepository.instance.blockedSlots,
              builder: (context, allBlocked, _) {
                final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
                final advId = authId.isNotEmpty ? authId : profile.clientId;
                final activeConsults = allBookings
                    .where((b) =>
                        YanRoleDataCatalog.isSameParticipant(b.advocateId, advId) &&
                        b.isActiveStatus &&
                        !b.isExpired())
                    .toList()
                  ..sort((a, b) => a.slotStart.compareTo(b.slotStart));
                final blockedCount = allBlocked
                    .where((b) => YanRoleDataCatalog.isSameParticipant(b.advocateId, advId))
                    .length;

                return Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: const Color(0xFFDCEBFF)),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0xFF1677FF).withValues(alpha: 0.07),
                        blurRadius: 22,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: const Color(0xFFEBF4FF),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: const Icon(
                              Icons.calendar_month_rounded,
                              color: Color(0xFF1677FF),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Kalendarim va Konsultatsiyalar',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0B1F3A),
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${activeConsults.length} ta faol uchrashuv • $blockedCount ta yopilgan vaqt',
                                  style: const TextStyle(
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF1677FF),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Kelgusi 7 kunlik 24 soatlik jadvalingizni boshqaring: band kun yoki aniq soatlarni yoping va istalgan vaqtda qayta oching.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.42,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => AdvocateCalendarPage(
                                  profile: profile,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                          label: const Text(
                            'Kalendarni boshqarish',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1677FF),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _AdvokatContractsRoleView extends StatefulWidget {
  final UserProfileData profile;

  const _AdvokatContractsRoleView({super.key, required this.profile});

  @override
  State<_AdvokatContractsRoleView> createState() =>
      _AdvokatContractsRoleViewState();
}

class _AdvokatContractsRoleViewState extends State<_AdvokatContractsRoleView> {
  final Map<String, LawyerDirectoryProfile> _peerProfiles =
      <String, LawyerDirectoryProfile>{};
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isFetchingPeers = false;

  @override
  void initState() {
    super.initState();
    ContractLinkRepository.instance.links.addListener(_onLinksChanged);
    _fetchLinkedPeerProfiles();
  }

  @override
  void dispose() {
    ContractLinkRepository.instance.links.removeListener(_onLinksChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onLinksChanged() {
    _fetchLinkedPeerProfiles();
  }

  Future<void> _refreshAll() async {
    await ContractLinkRepository.instance.refreshAll();
    await _fetchLinkedPeerProfiles(force: true);
  }

  Future<void> _fetchLinkedPeerProfiles({bool force = false}) async {
    if (_isFetchingPeers && !force) return;
    final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
    final profileId = widget.profile.clientId;
    final effectiveAdvId = authId.isNotEmpty ? authId : profileId;
    if (effectiveAdvId.isEmpty) return;

    final myLinks = ContractLinkRepository.instance.links.value.where((l) {
      if (!l.isActive) return false;
      return YanRoleDataCatalog.isSameParticipant(l.advocateId, effectiveAdvId);
    });

    final idsToFetch = <String>{};
    for (final link in myLinks) {
      final cid = link.clientId.trim();
      if (cid.isEmpty) continue;
      if (force || !_peerProfiles.containsKey(cid.toLowerCase())) {
        idsToFetch.add(cid);
      }
    }
    if (idsToFetch.isEmpty) return;

    _isFetchingPeers = true;
    try {
      final rows = await Supabase.instance.client
          .from('profiles')
          .select()
          .inFilter('id', idsToFetch.toList(growable: false));

      final updated = <String, LawyerDirectoryProfile>{};
      for (final item in rows) {
        final map = Map<String, dynamic>.from(item as Map);
        final id = (map['id']?.toString() ?? '').trim();
        if (id.isEmpty) continue;
        final fullName = (map['full_name']?.toString() ?? '').trim();
        String clientAvatarB64 =
            (map['avatar_base64']?.toString() ?? '').trim();
        String clientAvatarUrl = (map['avatar_url']?.toString() ?? '').trim();
        bool clientIsOnline = false;
        final pubKey = map['public_key']?.toString();
        if (pubKey != null &&
            pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
          final cEnv = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);
          final cOnlineFlag = cEnv['is_online'] == true;
          final cLastSeen =
              DateTime.tryParse(cEnv['last_seen']?.toString() ?? '')?.toUtc();
          if (cOnlineFlag &&
              cLastSeen != null &&
              DateTime.now().toUtc().difference(cLastSeen).inSeconds.abs() <=
                  90) {
            clientIsOnline = true;
          }
          final cMeta = cEnv['advocate_profile'];
          if (cMeta is Map) {
            final ab = (cMeta['avatar_base64']?.toString() ?? '').trim();
            if (ab.isNotEmpty) clientAvatarB64 = ab;
            final au = (cMeta['avatar_url']?.toString() ?? '').trim();
            if (au.isNotEmpty) clientAvatarUrl = au;
          }
        }
        updated[id.toLowerCase()] = LawyerDirectoryProfile(
          id: id,
          fullName: fullName.isEmpty ? 'Rasmiy Mijoz' : fullName,
          avatarBase64: clientAvatarB64,
          avatarUrl: clientAvatarUrl,
          title: 'Shartnomali Mijoz',
          region: map['region']?.toString() ?? 'O‘zbekiston',
          specialization: 'Tasdiqlangan shartnoma',
          experienceYears: 1,
          rating: 5.0,
          feedbackCount: 1,
          wonCasesCount: 0,
          consultationPriceUzs: 0,
          contractMonthlyNote: 'Shartnoma faol',
          licenseNumber: 'FAOL',
          phone: map['phone']?.toString() ?? '+998',
          assistantName: '-',
          assistantRole: '',
          assistantPhone: '',
          bio: 'Siz bilan rasmiy shartnoma orqali bog‘langan mijoz.',
          feedbacks: const <LawyerFeedbackItem>[],
          isVerifiedPartner: true,
          isOnline: clientIsOnline,
        );
      }

      if (mounted && updated.isNotEmpty) {
        setState(() {
          _peerProfiles.addAll(updated);
        });
      }
    } catch (_) {
    } finally {
      _isFetchingPeers = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;

    return ValueListenableBuilder<List<AdvocateClientLink>>(
      valueListenable: ContractLinkRepository.instance.links,
      builder: (context, allLinks, _) {
        final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
        final profileId = widget.profile.clientId;
        final effectiveAdvId = authId.isNotEmpty ? authId : profileId;
        final allMyLinks = allLinks.where((l) {
          if (!l.isActive || effectiveAdvId.isEmpty) return false;
          return YanRoleDataCatalog.isSameParticipant(
            l.advocateId,
            effectiveAdvId,
          );
        }).toList();

        final q = _searchQuery.trim().toLowerCase();
        final filteredLinks = q.isEmpty
            ? allMyLinks
            : allMyLinks.where((l) {
                return l.clientName.toLowerCase().contains(q) ||
                    l.clientId.toLowerCase().contains(q) ||
                    l.advocateId.toLowerCase().contains(q);
              }).toList();

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: Container(
            color: _AdvokatPalette.mainBackground,
            child: Column(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, 14),
                  decoration: const BoxDecoration(
                    color: _AdvokatPalette.cardBackground,
                    border: Border(
                      bottom: BorderSide(
                        color: _AdvokatPalette.divider,
                        width: 1,
                      ),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: _AdvokatPalette.softBlue,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.handshake_rounded,
                          color: _AdvokatPalette.primaryBlue,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Shartnomalar',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: _AdvokatPalette.primaryText,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Tasdiqlangan mijoz shartnomalari (${allMyLinks.length} ta)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: _AdvokatPalette.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _refreshAll,
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _AdvokatPalette.softBlue,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _AdvokatPalette.divider,
                              ),
                            ),
                            child: const Icon(
                              CupertinoIcons.refresh,
                              color: _AdvokatPalette.primaryBlue,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Search Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.cardBackground,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: _AdvokatPalette.divider),
                    ),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: _AdvokatPalette.primaryText,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Mijoz yoki ID bo‘yicha qidirish',
                        hintStyle: const TextStyle(
                          fontSize: 13,
                          color: _AdvokatPalette.secondaryText,
                        ),
                        prefixIcon: const Icon(
                          CupertinoIcons.search,
                          size: 18,
                          color: _AdvokatPalette.secondaryText,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: _AdvokatPalette.secondaryText,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 11,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ClipRect(
                    child: RefreshIndicator(
                      color: _AdvokatPalette.primaryBlue,
                      onRefresh: _refreshAll,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: <Widget>[
                          if (filteredLinks.isNotEmpty) ...<Widget>[
                            _ClientSectionHeader(
                              icon: Icons.handshake_outlined,
                              title: 'Shartnomali mijozlar',
                              count: filteredLinks.length,
                            ),
                            const SizedBox(height: 10),
                          ],
                          ...filteredLinks.map((link) {
                            final fetched = _peerProfiles[
                                link.clientId.trim().toLowerCase()];
                            final clientPeer = LawyerDirectoryProfile(
                              id: link.clientId,
                              fullName: link.clientName.isEmpty
                                  ? (fetched?.fullName ?? 'Rasmiy Mijoz')
                                  : link.clientName,
                              avatarBase64: fetched?.avatarBase64 ?? '',
                              avatarUrl: fetched?.avatarUrl ?? '',
                              title: 'Shartnomali Mijoz',
                              region: fetched?.region ?? 'O‘zbekiston',
                              specialization: 'Tasdiqlangan shartnoma',
                              experienceYears: 1,
                              rating: 5.0,
                              feedbackCount: 1,
                              wonCasesCount: 0,
                              consultationPriceUzs: 0,
                              contractMonthlyNote: 'Shartnoma faol',
                              licenseNumber: link.invitationId ?? 'FAOL',
                              phone: fetched?.phone ?? '+998',
                              assistantName: '-',
                              assistantRole: '',
                              assistantPhone: '',
                              bio:
                                  'Siz bilan rasmiy shartnoma orqali bog‘langan mijoz.',
                              feedbacks: const <LawyerFeedbackItem>[],
                              isOnline: fetched?.isOnline ?? false,
                            );
                            return _LinkedContractCard(
                              link: link,
                              isAdvocateView: true,
                              peerAvatarBase64: fetched?.avatarBase64,
                              peerAvatarUrl: fetched?.avatarUrl,
                              peerIsOnline: fetched?.isOnline ?? false,
                              onOpenChat: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AdvocateClientChatPage(
                                      lawyer: clientPeer,
                                      profile: widget.profile,
                                    ),
                                  ),
                                );
                              },
                              onStartCall: (isVideo) {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AdvocateClientChatPage(
                                      lawyer: clientPeer,
                                      profile: widget.profile,
                                      initialCallMode:
                                          isVideo ? 'video' : 'audio',
                                    ),
                                  ),
                                );
                              },
                            );
                          }),
                          if (filteredLinks.isEmpty)
                            _EnterpriseEmptyStateCard(
                              icon: Icons.handshake_outlined,
                              title: _searchQuery.isNotEmpty
                                  ? 'Qidiruv bo‘yicha shartnoma topilmadi'
                                  : 'Hozircha faol shartnomalar mavjud emas',
                              subtitle: _searchQuery.isNotEmpty
                                  ? 'Boshqa ism yoki ID bilan qayta urinib ko‘ring.'
                                  : 'Mijozlar Advokatxona bo‘limidan siz bilan shartnoma tuzganida bu yerda ko‘rinadi.',
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Advocate's `Mijozlar` Directory — categorizes clients by request type
/// (`Barchasi`, `Ariza yozdirish (30 daq)`, `Shartnomali`) with a real-time
/// 1-second ticking 30-minute countdown timer and direct E2EE Chat + Audio/Video call.
class _ClientsDirectoryRoleView extends StatefulWidget {
  final UserProfileData profile;
  final bool isAssistantView;

  const _ClientsDirectoryRoleView({
    super.key,
    required this.profile,
    this.isAssistantView = false,
  });

  @override
  State<_ClientsDirectoryRoleView> createState() =>
      _ClientsDirectoryRoleViewState();
}

class _ClientsDirectoryRoleViewState extends State<_ClientsDirectoryRoleView> {
  bool _isLoadingClients = true;
  String _selectedCategoryFilter = 'Barchasi';
  String _statusFilter = 'all'; // 'all' | 'active' | 'completed'
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  List<LawyerDirectoryProfile> _realClients = <LawyerDirectoryProfile>[];
  Set<String> _chatSenderNormIds = <String>{};
  Timer? _liveDeadlineTicker;

  static const List<String> _categoryTabs = <String>[
    'Barchasi',
    'Konsultatsiya',
    'Ariza yozdirish',
    'Shartnomalar',
  ];

  @override
  void initState() {
    super.initState();
    _refreshAllData();
    _liveDeadlineTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _liveDeadlineTicker?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshAllData() async {
    await ConsultationRepository.instance.refreshAll();
    await ContractLinkRepository.instance.refreshAll();
    await _YanE2eeCryptoEngine.syncArizaOrdersLedger();
    await _fetchRealClientsFromSupabase();
  }

  Future<void> _fetchRealClientsFromSupabase() async {
    if (mounted) setState(() => _isLoadingClients = true);
    try {
      final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
      final senderIds = <String>{};
      if (authId.isNotEmpty) {
        try {
          final msgRows = await Supabase.instance.client
              .from('chat_messages')
              .select('sender_id')
              .eq('receiver_id', authId)
              .order('sent_at', ascending: false)
              .limit(120);
          for (final row in msgRows) {
            final sid = (row['sender_id']?.toString() ?? '').trim();
            if (sid.isNotEmpty &&
                !YanRoleDataCatalog.isSameParticipant(sid, authId)) {
              senderIds.add(sid.toLowerCase());
            }
          }
        } catch (_) {}
      }

      final rows = await Supabase.instance.client
          .from('profiles')
          .select()
          .inFilter('role', const <String>['client', 'oddiy', 'mijoz']);

      final parsed = <LawyerDirectoryProfile>[];
      for (final item in rows) {
        final map = Map<String, dynamic>.from(item as Map);
        final id = map['id']?.toString() ?? '';
        final fullName = (map['full_name']?.toString() ?? '').trim();
        if (id.isNotEmpty) {
          String clientAvatarB64 =
              (map['avatar_base64']?.toString() ?? '').trim();
          String clientAvatarUrl = (map['avatar_url']?.toString() ?? '').trim();
          bool clientIsOnline = false;
          final pubKey = map['public_key']?.toString();
          if (pubKey != null &&
              pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
            final cEnv = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);
            final cOnlineFlag = cEnv['is_online'] == true;
            final cLastSeen =
                DateTime.tryParse(cEnv['last_seen']?.toString() ?? '')?.toUtc();
            if (cOnlineFlag &&
                cLastSeen != null &&
                DateTime.now().toUtc().difference(cLastSeen).inSeconds.abs() <=
                    90) {
              clientIsOnline = true;
            }
            final cMeta = cEnv['advocate_profile'];
            if (cMeta is Map) {
              final ab = (cMeta['avatar_base64']?.toString() ?? '').trim();
              if (ab.isNotEmpty) clientAvatarB64 = ab;
              final au = (cMeta['avatar_url']?.toString() ?? '').trim();
              if (au.isNotEmpty) clientAvatarUrl = au;
            }
          }
          parsed.add(
            LawyerDirectoryProfile(
              id: id,
              fullName: fullName.isEmpty ? 'Rasmiy Mijoz' : fullName,
              avatarBase64: clientAvatarB64,
              avatarUrl: clientAvatarUrl,
              title: 'YAN360 Mijozi',
              region: map['region']?.toString() ?? 'Toshkent shahri',
              specialization: 'Mijoz',
              experienceYears: 1,
              rating: 5.0,
              feedbackCount: 1,
              wonCasesCount: 0,
              consultationPriceUzs: 0,
              contractMonthlyNote: 'Himoyalangan muloqot',
              licenseNumber: 'Tasdiqlangan',
              phone: map['phone']?.toString() ?? '+998',
              assistantName: '-',
              assistantRole: '',
              assistantPhone: '',
              bio: 'YAN360 ilovasida rasmiy ro‘yxatdan o‘tgan mijoz.',
              feedbacks: const <LawyerFeedbackItem>[],
              isVerifiedPartner: true,
              isOnline: clientIsOnline,
            ),
          );
        }
      }
      if (mounted) {
        setState(() {
          _realClients = parsed;
          _chatSenderNormIds = senderIds;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingClients = false);
    }
  }

  LawyerDirectoryProfile? _findClientProfile(String clientId) {
    for (final c in _realClients) {
      if (YanRoleDataCatalog.isSameParticipant(c.id, clientId)) {
        return c;
      }
    }
    return null;
  }

  void _openClientChat(
    BuildContext context,
    LawyerDirectoryProfile clientPeer, {
    String? callMode,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdvocateClientChatPage(
          lawyer: clientPeer,
          profile: widget.profile,
          initialCallMode: callMode,
        ),
      ),
    );
  }

  String _searchHintForTab() {
    switch (_selectedCategoryFilter) {
      case 'Konsultatsiya':
        return 'Mijoz yoki sana bo‘yicha qidirish';
      case 'Ariza yozdirish':
        return 'Ariza raqami yoki mijoz bo‘yicha qidirish';
      case 'Shartnomalar':
        return 'Mijoz yoki ID bo‘yicha qidirish';
      default:
        return 'Mijoz yoki ariza bo‘yicha qidirish';
    }
  }

  void _showStatusFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          decoration: const BoxDecoration(
            color: _AdvokatPalette.cardBackground,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.divider,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Holat bo‘yicha saralash',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _AdvokatPalette.primaryText,
                  ),
                ),
                const SizedBox(height: 12),
                _buildFilterChoiceRow(
                  sheetCtx,
                  value: 'all',
                  label: 'Barcha holatlar',
                  icon: Icons.layers_outlined,
                ),
                _buildFilterChoiceRow(
                  sheetCtx,
                  value: 'active',
                  label: 'Faol va jarayonda',
                  icon: Icons.bolt_rounded,
                ),
                _buildFilterChoiceRow(
                  sheetCtx,
                  value: 'completed',
                  label: 'Yakunlangan va topshirilgan',
                  icon: Icons.check_circle_outline_rounded,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFilterChoiceRow(
    BuildContext sheetCtx, {
    required String value,
    required String label,
    required IconData icon,
  }) {
    final selected = _statusFilter == value;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          setState(() => _statusFilter = value);
          Navigator.of(sheetCtx).pop();
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? _AdvokatPalette.softBlue
                : _AdvokatPalette.mainBackground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? _AdvokatPalette.primaryBlue
                  : _AdvokatPalette.divider,
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 18,
                color: selected
                    ? _AdvokatPalette.primaryBlue
                    : _AdvokatPalette.secondaryText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? _AdvokatPalette.primaryBlue
                        : _AdvokatPalette.primaryText,
                  ),
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_rounded,
                  size: 18,
                  color: _AdvokatPalette.primaryBlue,
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showArizaDetailsSheet(
    BuildContext context,
    ArizaOrderItem order,
    LawyerDirectoryProfile clientPeer,
    DateTime now,
  ) {
    final isDone = order.isEffectivelyCompleted(now);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          decoration: const BoxDecoration(
            color: _AdvokatPalette.cardBackground,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: _AdvokatPalette.divider,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _AdvokatPalette.primaryBlue,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        order.categoryType.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isDone
                            ? _AdvokatPalette.softGreen
                            : _AdvokatPalette.softAmber,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        order.formatCountdown(now),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isDone
                              ? _AdvokatPalette.successGreen
                              : _AdvokatPalette.warningAmber,
                        ),
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: order.id));
                        if (sheetCtx.mounted) {
                          ScaffoldMessenger.maybeOf(sheetCtx)?.showSnackBar(
                            const SnackBar(
                              content: Text('Ariza ID nusxalandi'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              order.id,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _AdvokatPalette.secondaryText,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.copy_rounded,
                              size: 13,
                              color: _AdvokatPalette.primaryBlue,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  order.clientName,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _AdvokatPalette.primaryText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${order.clientPhone} • ${order.subjectTitle}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: _AdvokatPalette.secondaryText,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _AdvokatPalette.mainBackground,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _AdvokatPalette.divider),
                  ),
                  child: Text(
                    order.detailedStatement.isEmpty
                        ? 'Tavsif kiritilmagan.'
                        : order.detailedStatement,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: _AdvokatPalette.primaryText,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    const Icon(
                      CupertinoIcons.paperclip,
                      size: 15,
                      color: _AdvokatPalette.secondaryText,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${order.attachmentNames.length} ta ilova hujjat',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _AdvokatPalette.secondaryText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.of(sheetCtx).pop();
                            _openClientChat(context, clientPeer);
                          },
                          icon: const Icon(
                            CupertinoIcons.chat_bubble_text_fill,
                            size: 16,
                          ),
                          label: const Text(
                            'Chat / Ariza',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _AdvokatPalette.primaryBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
    final profileId = widget.profile.clientId;
    final effectiveAdvId = authId.isNotEmpty ? authId : profileId;
    final q = _searchQuery.trim().toLowerCase();

    final allArizaOrders = YanRoleDataCatalog.arizaOrders.value.where((o) {
      return (authId.isNotEmpty &&
              YanRoleDataCatalog.isSameParticipant(o.advocateId, authId)) ||
          (profileId.isNotEmpty &&
              YanRoleDataCatalog.isSameParticipant(o.advocateId, profileId));
    }).toList(growable: false);

    final filteredArizaOrders = allArizaOrders.where((o) {
      final done = o.isEffectivelyCompleted(now);
      if (_statusFilter == 'active' && done) return false;
      if (_statusFilter == 'completed' && !done) return false;
      if (q.isEmpty) return true;
      return o.clientName.toLowerCase().contains(q) ||
          o.clientPhone.toLowerCase().contains(q) ||
          o.id.toLowerCase().contains(q) ||
          o.detailedStatement.toLowerCase().contains(q);
    }).toList(growable: false);

    final topPad = MediaQuery.paddingOf(context).top;

    return ValueListenableBuilder<List<ConsultationBooking>>(
      valueListenable: ConsultationRepository.instance.consultations,
      builder: (context, allBookings, _) {
        final myConsultsAll = allBookings
            .where(
              (b) =>
                  effectiveAdvId.isNotEmpty &&
                  YanRoleDataCatalog.isSameParticipant(
                    b.advocateId,
                    effectiveAdvId,
                  ),
            )
            .toList()
          ..sort((a, b) {
            final aExp = a.isExpired(now) ? 1 : 0;
            final bExp = b.isExpired(now) ? 1 : 0;
            if (aExp != bExp) return aExp.compareTo(bExp);
            return a.slotStart.compareTo(b.slotStart);
          });

        final filteredConsults = myConsultsAll.where((b) {
          final done = b.isExpired(now);
          if (_statusFilter == 'active' && done) return false;
          if (_statusFilter == 'completed' && !done) return false;
          if (q.isEmpty) return true;
          return b.clientName.toLowerCase().contains(q) ||
              b.friendlyDateLabel.toLowerCase().contains(q) ||
              b.timeRangeLabel.toLowerCase().contains(q) ||
              b.clientPhone.toLowerCase().contains(q);
        }).toList(growable: false);

        return ValueListenableBuilder<List<ContractInvitation>>(
          valueListenable: ContractLinkRepository.instance.invitations,
          builder: (context, allInvitations, _) {
            final myPendingInvitesAll = allInvitations.where((inv) {
              if (!inv.isPending || effectiveAdvId.isEmpty) return false;
              return YanRoleDataCatalog.isSameParticipant(
                inv.advocateId,
                effectiveAdvId,
              );
            }).toList(growable: false);

            final filteredPendingInvites = myPendingInvitesAll.where((inv) {
              if (_statusFilter == 'completed') return false;
              if (q.isEmpty) return true;
              return inv.clientName.toLowerCase().contains(q) ||
                  inv.clientId.toLowerCase().contains(q) ||
                  inv.caseSummary.toLowerCase().contains(q);
            }).toList(growable: false);

            return ValueListenableBuilder<Map<String, int>>(
              valueListenable: YanUnreadChatTracker.instance.unreadBySender,
              builder: (context, unreadMap, _) {
                return ValueListenableBuilder<List<AdvocateClientLink>>(
                  valueListenable: ContractLinkRepository.instance.links,
                  builder: (context, allLinks, _) {
                    final myLinkedAll = allLinks.where((l) {
                      if (!l.isActive || effectiveAdvId.isEmpty) return false;
                      return YanRoleDataCatalog.isSameParticipant(
                        l.advocateId,
                        effectiveAdvId,
                      );
                    }).toList(growable: false);

                    final filteredLinked = myLinkedAll.where((l) {
                      if (_statusFilter == 'completed') return false;
                      if (q.isEmpty) return true;
                      return l.clientName.toLowerCase().contains(q) ||
                          l.clientId.toLowerCase().contains(q) ||
                          l.advocateId.toLowerCase().contains(q);
                    }).toList(growable: false);

                    final filteredRealClients = _realClients.where((c) {
                      if (q.isEmpty) return true;
                      return c.fullName.toLowerCase().contains(q) ||
                          c.phone.toLowerCase().contains(q) ||
                          c.id.toLowerCase().contains(q);
                    }).toList()
                      ..sort((a, b) {
                        final aUnread =
                            YanUnreadChatTracker.instance.countForSender(a.id);
                        final bUnread =
                            YanUnreadChatTracker.instance.countForSender(b.id);
                        if (aUnread != bUnread) return bUnread.compareTo(aUnread);
                        final aChatted =
                            _chatSenderNormIds.contains(a.id.toLowerCase()) ? 1 : 0;
                        final bChatted =
                            _chatSenderNormIds.contains(b.id.toLowerCase()) ? 1 : 0;
                        if (aChatted != bChatted) return bChatted.compareTo(aChatted);
                        return a.fullName.compareTo(b.fullName);
                      });

                    // Real summary stats for Barchasi
                    final activeCount =
                        myLinkedAll.length +
                        myPendingInvitesAll.length +
                        myConsultsAll.where((b) => !b.isExpired(now)).length +
                        allArizaOrders
                            .where((o) => !o.isEffectivelyCompleted(now))
                            .length;
                    final completedCount =
                        myConsultsAll.where((b) => b.isExpired(now)).length +
                        allArizaOrders
                            .where((o) => o.isEffectivelyCompleted(now))
                            .length;
                    final totalRecordsCount =
                        _realClients.length >
                                (myLinkedAll.length +
                                    myPendingInvitesAll.length +
                                    myConsultsAll.length +
                                    allArizaOrders.length)
                            ? _realClients.length
                            : (myLinkedAll.length +
                                myPendingInvitesAll.length +
                                myConsultsAll.length +
                                allArizaOrders.length);

            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.dark,
              child: Container(
                color: _AdvokatPalette.mainBackground,
                child: Column(
                  children: <Widget>[
                    // 1. Clean White + Signature YAN360 Blue Header
                    Container(
                      width: double.infinity,
                      padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, 14),
                      decoration: const BoxDecoration(
                        color: _AdvokatPalette.cardBackground,
                        border: Border(
                          bottom: BorderSide(
                            color: _AdvokatPalette.divider,
                            width: 1,
                          ),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: _AdvokatPalette.softBlue,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: const Icon(
                              CupertinoIcons.person_2_fill,
                              color: _AdvokatPalette.primaryBlue,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  widget.isAssistantView
                                      ? 'Yordamchi: Mijozlar'
                                      : 'Mijozlar',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: _AdvokatPalette.primaryText,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Mijozlar va murojaatlar',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: _AdvokatPalette.secondaryText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _refreshAllData,
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: _AdvokatPalette.softBlue,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _AdvokatPalette.divider,
                                  ),
                                ),
                                child: _isLoadingClients
                                    ? const CupertinoActivityIndicator(
                                        color: _AdvokatPalette.primaryBlue,
                                      )
                                    : const Icon(
                                        CupertinoIcons.refresh,
                                        size: 18,
                                        color: _AdvokatPalette.primaryBlue,
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 2. Pinned Category Pill Tabs
                    Container(
                      width: double.infinity,
                      color: _AdvokatPalette.mainBackground,
                      padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        physics: const BouncingScrollPhysics(),
                        child: Row(
                          children: _categoryTabs.map((tab) {
                            final selected = _selectedCategoryFilter == tab;
                            final label = tab == 'Konsultatsiya'
                                ? 'Konsultatsiya (${myConsultsAll.length})'
                                : tab == 'Ariza yozdirish'
                                ? 'Ariza yozdirish (${allArizaOrders.length})'
                                : tab == 'Shartnomalar'
                                ? 'Shartnomalar (${myLinkedAll.length + myPendingInvitesAll.length})'
                                : tab;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () => setState(
                                    () => _selectedCategoryFilter = tab,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 170),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 15,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? _AdvokatPalette.primaryBlue
                                          : _AdvokatPalette.inactivePill,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: selected
                                            ? _AdvokatPalette.primaryBlue
                                            : _AdvokatPalette.divider,
                                      ),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: selected
                                            ? Colors.white
                                            : _AdvokatPalette.primaryText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),

                    // 3. Pinned Search Bar + Status Filter Button
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                      decoration: const BoxDecoration(
                        color: _AdvokatPalette.mainBackground,
                        border: Border(
                          bottom: BorderSide(
                            color: _AdvokatPalette.divider,
                            width: 1,
                          ),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Container(
                              height: 44,
                              decoration: BoxDecoration(
                                color: _AdvokatPalette.cardBackground,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: _AdvokatPalette.divider,
                                ),
                              ),
                              child: TextField(
                                controller: _searchController,
                                onChanged: (v) =>
                                    setState(() => _searchQuery = v),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  color: _AdvokatPalette.primaryText,
                                ),
                                decoration: InputDecoration(
                                  hintText: _searchHintForTab(),
                                  hintStyle: const TextStyle(
                                    fontSize: 13,
                                    color: _AdvokatPalette.secondaryText,
                                  ),
                                  prefixIcon: const Icon(
                                    CupertinoIcons.search,
                                    size: 18,
                                    color: _AdvokatPalette.secondaryText,
                                  ),
                                  suffixIcon: _searchQuery.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                            color:
                                                _AdvokatPalette.secondaryText,
                                          ),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() => _searchQuery = '');
                                          },
                                        )
                                      : null,
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: _statusFilter != 'all'
                                ? _AdvokatPalette.softBlue
                                : _AdvokatPalette.cardBackground,
                            borderRadius: BorderRadius.circular(13),
                            child: InkWell(
                              onTap: _showStatusFilterSheet,
                              borderRadius: BorderRadius.circular(13),
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: _statusFilter != 'all'
                                        ? _AdvokatPalette.primaryBlue
                                        : _AdvokatPalette.divider,
                                  ),
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: <Widget>[
                                    Icon(
                                      Icons.tune_rounded,
                                      size: 20,
                                      color: _statusFilter != 'all'
                                          ? _AdvokatPalette.primaryBlue
                                          : _AdvokatPalette.primaryText,
                                    ),
                                    if (_statusFilter != 'all')
                                      Positioned(
                                        top: 8,
                                        right: 8,
                                        child: Container(
                                          width: 7,
                                          height: 7,
                                          decoration: const BoxDecoration(
                                            color: _AdvokatPalette.primaryBlue,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 4. Scrollable Content Area (clipped cleanly below header + tabs + search)
                    Expanded(
                      child: ClipRect(
                        child: RefreshIndicator(
                          color: _AdvokatPalette.primaryBlue,
                          onRefresh: _refreshAllData,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                            children: <Widget>[
                              if (_selectedCategoryFilter == 'Barchasi')
                                ..._buildBarchasiOverview(
                                  context: context,
                                  now: now,
                                  pendingInvites: filteredPendingInvites,
                                  consults: filteredConsults,
                                  arizaOrders: filteredArizaOrders,
                                  linkedClients: filteredLinked,
                                  realClients: filteredRealClients,
                                  totalCount: totalRecordsCount,
                                  activeCount: activeCount,
                                  completedCount: completedCount,
                                )
                              else if (_selectedCategoryFilter ==
                                  'Konsultatsiya')
                                ..._buildKonsultatsiyaSection(
                                  context: context,
                                  consults: filteredConsults,
                                )
                              else if (_selectedCategoryFilter ==
                                  'Ariza yozdirish')
                                ..._buildArizaSection(
                                  context: context,
                                  now: now,
                                  arizaOrders: filteredArizaOrders,
                                )
                              else
                                ..._buildShartnomalarSection(
                                  context: context,
                                  pendingInvites: filteredPendingInvites,
                                  linkedClients: filteredLinked,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  List<Widget> _buildBarchasiOverview({
    required BuildContext context,
    required DateTime now,
    required List<ContractInvitation> pendingInvites,
    required List<ConsultationBooking> consults,
    required List<ArizaOrderItem> arizaOrders,
    required List<AdvocateClientLink> linkedClients,
    required List<LawyerDirectoryProfile> realClients,
    required int totalCount,
    required int activeCount,
    required int completedCount,
  }) {
    final widgets = <Widget>[];

    // Summary Statistics Row (real counts)
    widgets.add(
      Row(
        children: <Widget>[
          Expanded(
            child: _ClientSummaryStatCard(
              icon: CupertinoIcons.person_2_fill,
              iconColor: _AdvokatPalette.primaryBlue,
              iconBg: _AdvokatPalette.softBlue,
              value: '$totalCount',
              label: 'Jami murojaat',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ClientSummaryStatCard(
              icon: Icons.check_circle_rounded,
              iconColor: _AdvokatPalette.successGreen,
              iconBg: _AdvokatPalette.softGreen,
              value: '$activeCount',
              label: 'Faol',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ClientSummaryStatCard(
              icon: Icons.history_rounded,
              iconColor: _AdvokatPalette.secondaryText,
              iconBg: _AdvokatPalette.inactivePill,
              value: '$completedCount',
              label: 'Yakunlangan',
            ),
          ),
        ],
      ),
    );
    widgets.add(const SizedBox(height: 18));

    if (pendingInvites.isNotEmpty) {
      widgets.add(
        _ClientSectionHeader(
          icon: Icons.mark_email_unread_outlined,
          title: 'Kutilayotgan shartnoma takliflari',
          count: pendingInvites.length,
          onTapAction: () =>
              setState(() => _selectedCategoryFilter = 'Shartnomalar'),
        ),
      );
      widgets.add(const SizedBox(height: 10));
      widgets.addAll(
        pendingInvites.map((inv) => _buildPendingInviteCard(context, inv)),
      );
      widgets.add(const SizedBox(height: 14));
    }

    if (consults.isNotEmpty) {
      widgets.add(
        _ClientSectionHeader(
          icon: Icons.event_available_outlined,
          title: 'Band qilingan konsultatsiyalar',
          count: consults.length,
          onTapAction: () =>
              setState(() => _selectedCategoryFilter = 'Konsultatsiya'),
        ),
      );
      widgets.add(const SizedBox(height: 10));
      widgets.addAll(
        consults.take(3).map((b) => _buildConsultationCard(context, b)),
      );
      widgets.add(const SizedBox(height: 14));
    }

    if (arizaOrders.isNotEmpty) {
      widgets.add(
        _ClientSectionHeader(
          icon: CupertinoIcons.doc_text,
          title: 'Ariza buyurtmalari',
          count: arizaOrders.length,
          onTapAction: () =>
              setState(() => _selectedCategoryFilter = 'Ariza yozdirish'),
        ),
      );
      widgets.add(const SizedBox(height: 10));
      widgets.addAll(
        arizaOrders.take(3).map((o) => _buildArizaCard(context, o, now)),
      );
      widgets.add(const SizedBox(height: 14));
    }

    if (linkedClients.isNotEmpty) {
      widgets.add(
        _ClientSectionHeader(
          icon: Icons.handshake_outlined,
          title: 'Shartnomali mijozlar',
          count: linkedClients.length,
          onTapAction: () =>
              setState(() => _selectedCategoryFilter = 'Shartnomalar'),
        ),
      );
      widgets.add(const SizedBox(height: 10));
      widgets.addAll(
        linkedClients.map((l) => _buildContractClientCard(context, l)),
      );
    }

    if (realClients.isNotEmpty) {
      if (linkedClients.isNotEmpty || consults.isNotEmpty || arizaOrders.isNotEmpty || pendingInvites.isNotEmpty) {
        widgets.add(const SizedBox(height: 14));
      }
      widgets.add(
        _ClientSectionHeader(
          icon: CupertinoIcons.person_2,
          title: 'Mijozlar va yangi yozishmalar',
          count: realClients.length,
        ),
      );
      widgets.add(const SizedBox(height: 10));
      widgets.addAll(
        realClients.map((clientPeer) => _buildRegisteredClientCard(context, clientPeer)),
      );
    }

    if (pendingInvites.isEmpty &&
        consults.isEmpty &&
        arizaOrders.isEmpty &&
        linkedClients.isEmpty &&
        realClients.isEmpty) {
      if (_isLoadingClients) {
        widgets.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Center(
              child: CupertinoActivityIndicator(
                radius: 14,
                color: _AdvokatPalette.primaryBlue,
              ),
            ),
          ),
        );
      } else {
        widgets.add(
          _EnterpriseEmptyStateCard(
            icon: Icons.people_outline_rounded,
            title: _searchQuery.isNotEmpty
                ? 'Qidiruv bo‘yicha natija topilmadi'
                : 'Hozircha mijozlar va murojaatlar yo‘q',
            subtitle: _searchQuery.isNotEmpty
                ? 'Boshqa so‘z yoki ID bilan qayta urinib ko‘ring.'
                : 'Mijozlar konsultatsiya band qilganda, ariza yuborganda yoki shartnoma tuzganda shu yerda ko‘rinadi.',
          ),
        );
      }
    }

    return widgets;
  }

  List<Widget> _buildKonsultatsiyaSection({
    required BuildContext context,
    required List<ConsultationBooking> consults,
  }) {
    if (consults.isEmpty) {
      return <Widget>[
        _EnterpriseEmptyStateCard(
          icon: Icons.event_note_rounded,
          title: _searchQuery.isNotEmpty
              ? 'Qidiruv bo‘yicha konsultatsiya topilmadi'
              : 'Hozircha band qilingan konsultatsiyalar yo‘q',
          subtitle:
              'Mijozlar sizga konsultatsiya band qilishi bilan shu yerda real vaqtda ko‘rinadi.',
        ),
      ];
    }
    return <Widget>[
      _ClientSectionHeader(
        icon: Icons.event_available_outlined,
        title: 'Band qilingan konsultatsiyalar',
        count: consults.length,
      ),
      const SizedBox(height: 10),
      ...consults.map((b) => _buildConsultationCard(context, b)),
    ];
  }

  Widget _buildConsultationCard(
    BuildContext context,
    ConsultationBooking booking,
  ) {
    final matched = _findClientProfile(booking.clientId);
    return _PinnedConsultationBannerCard(
      booking: booking,
      isAdvocateView: true,
      onOpenChat: () {
        final peer = LawyerDirectoryProfile(
          id: booking.clientId,
          fullName: booking.clientName,
          avatarBase64: matched?.avatarBase64 ?? '',
          avatarUrl: matched?.avatarUrl ?? '',
          title: 'Konsultatsiya Mijozi',
          region: booking.clientRegion.isEmpty
              ? (matched?.region ?? 'O‘zbekiston')
              : booking.clientRegion,
          specialization:
              '${booking.friendlyDateLabel} • ${booking.timeRangeLabel}',
          experienceYears: 1,
          rating: 5.0,
          feedbackCount: 1,
          wonCasesCount: 0,
          consultationPriceUzs: 0,
          contractMonthlyNote: 'Konsultatsiya',
          licenseNumber: booking.id,
          phone: booking.clientPhone,
          assistantName: '-',
          assistantRole: '',
          assistantPhone: '',
          bio: 'Video konsultatsiya band qilgan mijoz.',
          feedbacks: const <LawyerFeedbackItem>[],
          isOnline: matched?.isOnline ?? false,
        );
        _openClientChat(context, peer);
      },
    );
  }

  List<Widget> _buildArizaSection({
    required BuildContext context,
    required DateTime now,
    required List<ArizaOrderItem> arizaOrders,
  }) {
    if (arizaOrders.isEmpty) {
      return <Widget>[
        _EnterpriseEmptyStateCard(
          icon: CupertinoIcons.doc_text,
          title: _searchQuery.isNotEmpty
              ? 'Qidiruv bo‘yicha ariza topilmadi'
              : 'Hozircha ariza buyurtmalari yo‘q',
          subtitle:
              'Mijozlar "Advokatga ariza yozdirish" orqali murojaat yuborganda shu yerda ko‘rinadi.',
        ),
      ];
    }
    return <Widget>[
      _ClientSectionHeader(
        icon: CupertinoIcons.doc_text,
        title: 'Ariza buyurtmalari',
        count: arizaOrders.length,
      ),
      const SizedBox(height: 10),
      ...arizaOrders.map((o) => _buildArizaCard(context, o, now)),
    ];
  }

  Widget _buildArizaCard(
    BuildContext context,
    ArizaOrderItem order,
    DateTime now,
  ) {
    final matched = _findClientProfile(order.clientId);
    final clientPeer = LawyerDirectoryProfile(
      id: order.clientId,
      fullName: order.clientName,
      avatarBase64: matched?.avatarBase64 ?? '',
      avatarUrl: matched?.avatarUrl ?? '',
      title: 'Ariza buyurtmachisi (${order.id})',
      region: order.clientRegion,
      specialization: order.categoryType,
      experienceYears: 1,
      rating: 5.0,
      feedbackCount: 1,
      wonCasesCount: 0,
      consultationPriceUzs: 0,
      contractMonthlyNote: '30 daqiqalik ariza buyurtmasi',
      licenseNumber: order.id,
      phone: order.clientPhone,
      assistantName: '-',
      assistantRole: '',
      assistantPhone: '',
      bio: order.detailedStatement,
      feedbacks: const <LawyerFeedbackItem>[],
      isVerifiedPartner: true,
      isOnline: matched?.isOnline ?? false,
    );

    final isDone = order.isEffectivelyCompleted(now);
    final isLate = !isDone && order.isAdvocateLate(now);
    final statusBg = isDone
        ? _AdvokatPalette.softGreen
        : isLate
        ? _AdvokatPalette.softRed
        : _AdvokatPalette.softAmber;
    final statusColor = isDone
        ? _AdvokatPalette.successGreen
        : isLate
        ? _AdvokatPalette.errorRed
        : _AdvokatPalette.warningAmber;
    final statusIcon = isDone
        ? Icons.check_circle_rounded
        : isLate
        ? Icons.warning_amber_rounded
        : Icons.timer_rounded;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdvokatPalette.divider, width: 1),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0A142033),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Row 1: Type badge, submission status, subtle copyable ID
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _AdvokatPalette.primaryBlue,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  order.categoryType.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(statusIcon, size: 12.5, color: statusColor),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          isDone ? 'Topshirilgan' : order.formatCountdown(now),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: order.id));
                  if (context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text('Ariza ID nusxalandi'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  }
                },
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Text(
                    order.id,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: _AdvokatPalette.secondaryText,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Row 2: Client avatar, prominent name, phone number
          Row(
            children: <Widget>[
              _LawyerAvatarPortrait(
                initials: clientPeer.initials,
                avatarBase64: clientPeer.avatarBase64,
                avatarUrl: clientPeer.avatarUrl,
                isOnline: clientPeer.isOnline,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      order.clientName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _AdvokatPalette.primaryText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.phone_outlined,
                          size: 13,
                          color: _AdvokatPalette.primaryBlue,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            order.clientPhone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: _AdvokatPalette.secondaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Row 3: Application description in clean neutral box
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _AdvokatPalette.mainBackground,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              order.detailedStatement.isEmpty
                  ? order.subjectTitle
                  : order.detailedStatement,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                color: _AdvokatPalette.primaryText,
                height: 1.38,
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Row 4: Attached document count + Batafsil action
          Row(
            children: <Widget>[
              const Icon(
                CupertinoIcons.paperclip,
                size: 14,
                color: _AdvokatPalette.secondaryText,
              ),
              const SizedBox(width: 5),
              Text(
                '${order.attachmentNames.length} ta hujjat',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _AdvokatPalette.secondaryText,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: () =>
                    _showArizaDetailsSheet(context, order, clientPeer, now),
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Batafsil',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _AdvokatPalette.primaryBlue,
                        ),
                      ),
                      SizedBox(width: 3),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: _AdvokatPalette.primaryBlue,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Row 5: Phone, Video, Chat / Ariza action row
          Row(
            children: <Widget>[
              Material(
                color: _AdvokatPalette.softBlue,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () =>
                      _openClientChat(context, clientPeer, callMode: 'audio'),
                  borderRadius: BorderRadius.circular(12),
                  child: const SizedBox(
                    width: 44,
                    height: 42,
                    child: Icon(
                      Icons.call_rounded,
                      size: 19,
                      color: _AdvokatPalette.primaryBlue,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: _AdvokatPalette.softBlue,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () =>
                      _openClientChat(context, clientPeer, callMode: 'video'),
                  borderRadius: BorderRadius.circular(12),
                  child: const SizedBox(
                    width: 44,
                    height: 42,
                    child: Icon(
                      Icons.videocam_rounded,
                      size: 19,
                      color: _AdvokatPalette.primaryBlue,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ValueListenableBuilder<Map<String, int>>(
                  valueListenable: YanUnreadChatTracker.instance.unreadBySender,
                  builder: (context, _, __) {
                    final unread =
                        YanUnreadChatTracker.instance.countForSender(order.clientId);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        SizedBox(
                          width: double.infinity,
                          height: 42,
                          child: ElevatedButton.icon(
                            onPressed: () => _openClientChat(context, clientPeer),
                            icon: const Icon(
                              CupertinoIcons.chat_bubble_text_fill,
                              size: 16,
                            ),
                            label: const Text(
                              'Chat / Ariza',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _AdvokatPalette.primaryBlue,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        if (unread > 0)
                          Positioned(
                            top: -7,
                            right: -5,
                            child: IgnorePointer(
                              child: UnreadCountBadge(
                                count: unread,
                                compact: true,
                                borderColor: _AdvokatPalette.cardBackground,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildShartnomalarSection({
    required BuildContext context,
    required List<ContractInvitation> pendingInvites,
    required List<AdvocateClientLink> linkedClients,
  }) {
    if (pendingInvites.isEmpty && linkedClients.isEmpty) {
      return <Widget>[
        _EnterpriseEmptyStateCard(
          icon: Icons.handshake_outlined,
          title: _searchQuery.isNotEmpty
              ? 'Qidiruv bo‘yicha shartnomali mijoz topilmadi'
              : 'Hozircha shartnomali mijozlar yo‘q',
          subtitle:
              'Mijoz shartnoma taklifi yuborganda yoki tasdiqlanganda avtomatik shu ro‘yxatga qo‘shiladi.',
        ),
      ];
    }
    return <Widget>[
      if (pendingInvites.isNotEmpty) ...<Widget>[
        _ClientSectionHeader(
          icon: Icons.mark_email_unread_outlined,
          title: 'Kutilayotgan shartnoma takliflari',
          count: pendingInvites.length,
        ),
        const SizedBox(height: 10),
        ...pendingInvites.map((inv) => _buildPendingInviteCard(context, inv)),
        const SizedBox(height: 14),
      ],
      if (linkedClients.isNotEmpty) ...<Widget>[
        _ClientSectionHeader(
          icon: Icons.handshake_outlined,
          title: 'Shartnomali mijozlar',
          count: linkedClients.length,
        ),
        const SizedBox(height: 10),
        ...linkedClients.map((l) => _buildContractClientCard(context, l)),
      ],
    ];
  }

  Widget _buildPendingInviteCard(
    BuildContext context,
    ContractInvitation inv,
  ) {
    final matched = _findClientProfile(inv.clientId);
    final peer = LawyerDirectoryProfile(
      id: inv.clientId,
      fullName: inv.clientName.isEmpty
          ? (matched?.fullName ?? 'Yangi Mijoz')
          : inv.clientName,
      avatarBase64: matched?.avatarBase64 ?? '',
      avatarUrl: matched?.avatarUrl ?? '',
      title: 'Shartnoma taklifi',
      region: matched?.region ?? 'O‘zbekiston',
      specialization: 'Shartnoma taklifi kutilmoqda',
      experienceYears: 1,
      rating: 5.0,
      feedbackCount: 1,
      wonCasesCount: 0,
      consultationPriceUzs: 0,
      contractMonthlyNote: 'Kutilmoqda',
      licenseNumber: inv.id,
      phone: matched?.phone ?? '+998',
      assistantName: '-',
      assistantRole: '',
      assistantPhone: '',
      bio: inv.caseSummary,
      feedbacks: const <LawyerFeedbackItem>[],
      isOnline: matched?.isOnline ?? false,
    );
    final unread = YanUnreadChatTracker.instance.countForSender(inv.clientId);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _AdvokatPalette.warningAmber.withValues(alpha: 0.55),
          width: 1.2,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0A142033),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              _LawyerAvatarPortrait(
                initials: peer.initials,
                avatarBase64: peer.avatarBase64,
                avatarUrl: peer.avatarUrl,
                isOnline: peer.isOnline,
                size: 46,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      peer.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _AdvokatPalette.primaryText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Yangi shartnoma taklifi yuborildi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _AdvokatPalette.warningAmber,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _AdvokatPalette.softAmber,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '● Kutilmoqda',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _AdvokatPalette.warningAmber,
                  ),
                ),
              ),
            ],
          ),
          if (inv.caseSummary.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _AdvokatPalette.mainBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                inv.caseSummary.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: _AdvokatPalette.primaryText,
                  height: 1.38,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              SizedBox(
                width: double.infinity,
                height: 42,
                child: ElevatedButton.icon(
                  onPressed: () => _openClientChat(context, peer),
                  icon: const Icon(
                    CupertinoIcons.chat_bubble_text_fill,
                    size: 16,
                  ),
                  label: const Text(
                    'Chatni ochish va tasdiqlash',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _AdvokatPalette.primaryBlue,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              if (unread > 0)
                Positioned(
                  top: -7,
                  right: -5,
                  child: IgnorePointer(
                    child: UnreadCountBadge(
                      count: unread,
                      compact: true,
                      borderColor: _AdvokatPalette.cardBackground,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRegisteredClientCard(
    BuildContext context,
    LawyerDirectoryProfile clientPeer,
  ) {
    final unread = YanUnreadChatTracker.instance.countForSender(clientPeer.id);
    final hasChatted = _chatSenderNormIds.contains(clientPeer.id.toLowerCase());
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: unread > 0
              ? _AdvokatPalette.primaryBlue.withValues(alpha: 0.45)
              : _AdvokatPalette.divider,
          width: unread > 0 ? 1.3 : 1,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x08142033),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          _LawyerAvatarPortrait(
            initials: clientPeer.initials,
            avatarBase64: clientPeer.avatarBase64,
            avatarUrl: clientPeer.avatarUrl,
            isOnline: clientPeer.isOnline,
            size: 46,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  clientPeer.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: _AdvokatPalette.primaryText,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  unread > 0
                      ? 'Yangi xabar keldi'
                      : hasChatted
                      ? 'Yozishma mavjud'
                      : clientPeer.isOnline
                      ? 'Onlayn • Mijoz'
                      : 'Mijoz',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: unread > 0
                        ? _AdvokatPalette.primaryBlue
                        : clientPeer.isOnline
                        ? _AdvokatPalette.successGreen
                        : _AdvokatPalette.secondaryText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: _AdvokatPalette.softBlue,
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              onTap: () =>
                  _openClientChat(context, clientPeer, callMode: 'audio'),
              borderRadius: BorderRadius.circular(11),
              child: const SizedBox(
                width: 38,
                height: 38,
                child: Icon(
                  Icons.call_rounded,
                  size: 18,
                  color: _AdvokatPalette.primaryBlue,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              SizedBox(
                height: 38,
                child: ElevatedButton.icon(
                  onPressed: () => _openClientChat(context, clientPeer),
                  icon: const Icon(
                    CupertinoIcons.chat_bubble_text_fill,
                    size: 14,
                  ),
                  label: const Text(
                    'Xabar',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _AdvokatPalette.primaryBlue,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                ),
              ),
              if (unread > 0)
                Positioned(
                  top: -7,
                  right: -5,
                  child: IgnorePointer(
                    child: UnreadCountBadge(
                      count: unread,
                      compact: true,
                      borderColor: _AdvokatPalette.cardBackground,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildContractClientCard(
    BuildContext context,
    AdvocateClientLink link,
  ) {
    final matchedClient = _findClientProfile(link.clientId);
    final peer = LawyerDirectoryProfile(
      id: link.clientId,
      fullName: link.clientName.isEmpty
          ? (matchedClient?.fullName ?? 'Rasmiy Mijoz')
          : link.clientName,
      avatarBase64: matchedClient?.avatarBase64 ?? '',
      avatarUrl: matchedClient?.avatarUrl ?? '',
      title: 'Shartnomali Mijoz',
      region: matchedClient?.region ?? 'O‘zbekiston',
      specialization: 'Shartnoma faol',
      experienceYears: 1,
      rating: 5.0,
      feedbackCount: 1,
      wonCasesCount: 0,
      consultationPriceUzs: 0,
      contractMonthlyNote: 'Shartnoma faol',
      licenseNumber: link.invitationId ?? 'FAOL',
      phone: matchedClient?.phone ?? '+998',
      assistantName: '-',
      assistantRole: '',
      assistantPhone: '',
      bio: 'Rasmiy shartnoma orqali bog‘langan mijoz.',
      feedbacks: const <LawyerFeedbackItem>[],
      isOnline: matchedClient?.isOnline ?? false,
    );
    return _LinkedContractCard(
      link: link,
      isAdvocateView: true,
      peerAvatarBase64: matchedClient?.avatarBase64,
      peerAvatarUrl: matchedClient?.avatarUrl,
      peerIsOnline: matchedClient?.isOnline ?? false,
      onOpenChat: () => _openClientChat(context, peer),
      onStartCall: (isVideo) => _openClientChat(
        context,
        peer,
        callMode: isVideo ? 'video' : 'audio',
      ),
    );
  }
}

class _ClientSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final int count;
  final VoidCallback? onTapAction;

  const _ClientSectionHeader({
    required this.icon,
    required this.title,
    required this.count,
    this.onTapAction,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 18, color: _AdvokatPalette.primaryNavy),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: _AdvokatPalette.primaryText,
            ),
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: onTapAction,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _AdvokatPalette.softBlue,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count ta',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _AdvokatPalette.primaryBlue,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ClientSummaryStatCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String value;
  final String label;

  const _ClientSummaryStatCard({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _AdvokatPalette.divider),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x08142033),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconBg,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: _AdvokatPalette.primaryText,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: _AdvokatPalette.secondaryText,
            ),
          ),
        ],
      ),
    );
  }
}

class _EnterpriseEmptyStateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EnterpriseEmptyStateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdvokatPalette.divider),
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: _AdvokatPalette.softBlue,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 24, color: _AdvokatPalette.primaryBlue),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _AdvokatPalette.primaryText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: _AdvokatPalette.secondaryText,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _AssistantTasksRoleView extends StatelessWidget {
  final UserProfileData profile;
  final VoidCallback? onOpenClients;

  const _AssistantTasksRoleView({
    super.key,
    required this.profile,
    this.onOpenClients,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 115),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: YanColors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: YanColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Advokat Yordamchisi Paneli',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: YanColors.primaryNavy,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Biriktirilgan advokat: ${profile.assignedLawyerName}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: YanColors.mutedText,
                ),
              ),
              if (onOpenClients != null) ...<Widget>[
                const SizedBox(height: 14),
                _SolidSecondaryButton(
                  label: 'Mijozlar ro‘yxatini ochish',
                  icon: Icons.people_alt_rounded,
                  onPressed: onOpenClients!,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// SHARED MONOCHROMATIC INPUTS & BUTTONS
// ============================================================================
class _UzbekPhoneField extends StatelessWidget {
  final TextEditingController controller;

  const _UzbekPhoneField({required this.controller});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.phone,
        cursorColor: const Color(0xFF1675D1),
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF172B4D),
          letterSpacing: 0.2,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: const Color(0xFFF8FAFD),
          hintText: '90 123 45 67',
          hintStyle: const TextStyle(
            fontSize: 14.2,
            fontWeight: FontWeight.w400,
            color: Color(0xFF94A3B8),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 14, right: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.phone_outlined,
                  color: Color(0xFF1675D1),
                  size: 19,
                ),
                const SizedBox(width: 8),
                const Text(
                  '+998',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF172B4D),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 1,
                  height: 20,
                  color: const Color(0xFFD5E0EE),
                ),
              ],
            ),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 0,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFDCE5F2), width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF1675D1), width: 1.5),
          ),
        ),
      ),
    );
  }
}

class _CleanTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final IconData icon;
  final bool obscureText;
  final TextInputType keyboardType;
  final int? maxLength;

  const _CleanTextField({
    required this.controller,
    required this.hintText,
    required this.icon,
    this.obscureText = false,
    this.keyboardType = TextInputType.text,
    this.maxLength,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: keyboardType,
        maxLength: maxLength,
        cursorColor: const Color(0xFF1675D1),
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF172B4D),
        ),
        decoration: InputDecoration(
          counterText: '',
          filled: true,
          fillColor: const Color(0xFFF8FAFD),
          hintText: hintText,
          hintStyle: const TextStyle(
            fontSize: 14.2,
            fontWeight: FontWeight.w400,
            color: Color(0xFF94A3B8),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          prefixIcon: Icon(icon, color: const Color(0xFF1675D1), size: 19),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFDCE5F2), width: 1),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF1675D1), width: 1.5),
          ),
        ),
      ),
    );
  }
}

class _SolidPrimaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;

  const _SolidPrimaryButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1675D1),
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFF1675D1).withValues(alpha: 0.55),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(icon, size: 18, color: Colors.white),
                ],
              ),
      ),
    );
  }
}

class _SolidSecondaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool active;

  const _SolidSecondaryButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor:
              active ? const Color(0xFF1675D1) : const Color(0xFFEAF3FD),
          foregroundColor:
              active ? Colors.white : const Color(0xFF12356B),
          elevation: 0,
          shadowColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: active
                  ? const Color(0xFF1675D1)
                  : const Color(0xFFD6E6FA),
              width: 1,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              icon,
              size: 17,
              color: active ? Colors.white : const Color(0xFF1675D1),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: active ? Colors.white : const Color(0xFF12356B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PinnedConsultationBannerCard extends StatelessWidget {
  final ConsultationBooking booking;
  final bool isAdvocateView;
  final VoidCallback onOpenChat;

  const _PinnedConsultationBannerCard({
    required this.booking,
    required this.isAdvocateView,
    required this.onOpenChat,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isLive = booking.isWithinLiveWindow(now);
    final isUpcoming = booking.isUpcoming(now);
    final peerLabel =
        isAdvocateView ? booking.clientName : booking.advocateName;

    final statusBg = isLive
        ? _AdvokatPalette.softGreen
        : isUpcoming
        ? _AdvokatPalette.softBlue
        : _AdvokatPalette.softGreen;
    final statusColor = isLive
        ? _AdvokatPalette.successGreen
        : isUpcoming
        ? _AdvokatPalette.primaryBlue
        : _AdvokatPalette.successGreen;
    final statusText = isLive
        ? 'Hozir faol • ${ConsultationSlotMath.formatCountdown(booking.remainingUntilEnd(now))}'
        : isUpcoming
        ? 'Kutilmoqda • ${ConsultationSlotMath.formatCountdown(booking.remainingUntilStart(now))}'
        : 'Yakunlandi';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onOpenChat,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: _AdvokatPalette.cardBackground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isLive
                  ? _AdvokatPalette.successGreen.withValues(alpha: 0.6)
                  : _AdvokatPalette.divider,
              width: isLive ? 1.4 : 1,
            ),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x0A142033),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: isLive
                      ? _AdvokatPalette.softGreen
                      : _AdvokatPalette.softBlue,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  isLive
                      ? Icons.videocam_rounded
                      : Icons.event_available_rounded,
                  color: isLive
                      ? _AdvokatPalette.successGreen
                      : _AdvokatPalette.primaryBlue,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            isLive
                                ? Icons.circle
                                : isUpcoming
                                ? Icons.schedule_rounded
                                : Icons.check_circle_rounded,
                            size: isLive ? 8 : 11.5,
                            color: statusColor,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              statusText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      peerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _AdvokatPalette.primaryText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${booking.friendlyDateLabel} • ${booking.timeRangeLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: _AdvokatPalette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              ValueListenableBuilder<Map<String, int>>(
                valueListenable: YanUnreadChatTracker.instance.unreadBySender,
                builder: (context, _, __) {
                  final peerId =
                      isAdvocateView ? booking.clientId : booking.advocateId;
                  final unread =
                      YanUnreadChatTracker.instance.countForSender(peerId);
                  return Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      if (isLive)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: _AdvokatPalette.successGreen,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            'Kirish',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        )
                      else
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: _AdvokatPalette.softBlue,
                            shape: BoxShape.circle,
                            border: Border.all(color: _AdvokatPalette.divider),
                          ),
                          child: const Icon(
                            CupertinoIcons.chat_bubble_text,
                            size: 18,
                            color: _AdvokatPalette.primaryBlue,
                          ),
                        ),
                      if (unread > 0)
                        Positioned(
                          top: -6,
                          right: -5,
                          child: IgnorePointer(
                            child: UnreadCountBadge(
                              count: unread,
                              compact: true,
                              borderColor: _AdvokatPalette.cardBackground,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkedContractCard extends StatelessWidget {
  final AdvocateClientLink link;
  final bool isAdvocateView;
  final String? peerAvatarBase64;
  final String? peerAvatarUrl;
  final bool peerIsOnline;
  final VoidCallback onOpenChat;
  final void Function(bool isVideo) onStartCall;

  const _LinkedContractCard({
    required this.link,
    required this.isAdvocateView,
    this.peerAvatarBase64,
    this.peerAvatarUrl,
    this.peerIsOnline = false,
    required this.onOpenChat,
    required this.onStartCall,
  });

  static String _initialsForName(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'M';
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final peerName = isAdvocateView
        ? (link.clientName.isEmpty ? 'Rasmiy Mijoz' : link.clientName)
        : (link.advocateName.isEmpty ? 'Shaxsiy Advokat' : link.advocateName);
    final roleLabel =
        isAdvocateView ? 'Shartnomali mijoz' : 'Shaxsiy advokatingiz';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _AdvokatPalette.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdvokatPalette.divider, width: 1),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0A142033),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Header: Avatar, Name + Verified Subtitle, Active Pill
          Row(
            children: <Widget>[
              _LawyerAvatarPortrait(
                initials: _initialsForName(peerName),
                isOnline: peerIsOnline,
                size: 46,
                avatarBase64: peerAvatarBase64,
                avatarUrl: peerAvatarUrl,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      peerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _AdvokatPalette.primaryText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(
                          Icons.verified_user_rounded,
                          size: 13.5,
                          color: _AdvokatPalette.successGreen,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            roleLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _AdvokatPalette.successGreen,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _AdvokatPalette.softGreen,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '● Faol',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _AdvokatPalette.successGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Independent Copyable Advokat ID & Mijoz ID Containers
          Row(
            children: <Widget>[
              Expanded(
                child: CopyableIdWidget(
                  label: 'Advokat ID',
                  fullId: link.advocateId,
                  displayId: ContractLinkRepository.instance.shortDisplayId(
                    link.advocateId,
                  ),
                  copiedMessage: 'Advokat ID nusxalandi',
                  icon: Icons.description_outlined,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CopyableIdWidget(
                  label: 'Mijoz ID',
                  fullId: link.clientId,
                  displayId: ContractLinkRepository.instance.shortDisplayId(
                    link.clientId,
                  ),
                  copiedMessage: 'Mijoz ID nusxalandi',
                  icon: Icons.badge_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Prominent Navy Work File Button
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              onPressed: () => CaseFolderPage.openFromLink(
                context,
                linkId: link.id,
                advocateId: link.advocateId,
                clientId: link.clientId,
                clientName: link.clientName,
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _AdvokatPalette.primaryBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Row(
                children: <Widget>[
                  Spacer(),
                  Icon(CupertinoIcons.folder_fill, size: 16),
                  SizedBox(width: 8),
                  Text(
                    'Ish jildi (9 modul)',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Spacer(),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: Colors.white70,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Action Row: Ish jarayoni, Chat, Phone, Video
          Row(
            children: <Widget>[
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CaseProgressStepperPage(
                            advocateId: link.advocateId,
                            clientId: link.clientId,
                            peerName: peerName,
                            isAdvocate: isAdvocateView,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.timeline_rounded, size: 15),
                    label: const Text(
                      'Ish jarayoni',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _AdvokatPalette.softBlue,
                      foregroundColor: _AdvokatPalette.primaryNavy,
                      side: const BorderSide(color: _AdvokatPalette.divider),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ValueListenableBuilder<Map<String, int>>(
                  valueListenable: YanUnreadChatTracker.instance.unreadBySender,
                  builder: (context, _, __) {
                    final peerId =
                        isAdvocateView ? link.clientId : link.advocateId;
                    final unread =
                        YanUnreadChatTracker.instance.countForSender(peerId);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        SizedBox(
                          width: double.infinity,
                          height: 40,
                          child: ElevatedButton.icon(
                            onPressed: onOpenChat,
                            icon: const Icon(
                              CupertinoIcons.chat_bubble_text_fill,
                              size: 15,
                            ),
                            label: const Text(
                              'Chat',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _AdvokatPalette.primaryBlue,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        if (unread > 0)
                          Positioned(
                            top: -7,
                            right: -5,
                            child: IgnorePointer(
                              child: UnreadCountBadge(
                                count: unread,
                                compact: true,
                                borderColor: _AdvokatPalette.cardBackground,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: _AdvokatPalette.softBlue,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () => onStartCall(false),
                  borderRadius: BorderRadius.circular(12),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.call_rounded,
                      size: 18,
                      color: _AdvokatPalette.primaryBlue,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Material(
                color: _AdvokatPalette.successGreen,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () => onStartCall(true),
                  borderRadius: BorderRadius.circular(12),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.videocam_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Syncs the authenticated user's (especially Advocate's) entered profile fields
/// to Supabase `profiles` (both `public_key` JSON envelope for zero-migration
/// compatibility and direct `profiles` columns when present).
Future<void> syncCurrentUserProfileToSupabase(UserProfileData p) async {
  final authUser = Supabase.instance.client.auth.currentUser;
  if (authUser == null) return;
  try {
    final myRow = await Supabase.instance.client
        .from('profiles')
        .select()
        .eq('id', authUser.id)
        .maybeSingle();

    final existingPubKey = myRow?['public_key']?.toString();
    final env = _YanE2eeCryptoEngine.decodeProfileEnvelope(existingPubKey);
    String avatarB64 = p.avatarBase64.trim();
    if (avatarB64.isEmpty && p.avatarFile != null && p.avatarFile!.existsSync()) {
      try {
        final rawBytes = await p.avatarFile!.readAsBytes();
        if (rawBytes.isNotEmpty && rawBytes.length <= 180000) {
          avatarB64 = base64Encode(rawBytes);
        }
      } catch (_) {}
    }

    // 1. Store PRIVATE PII strictly in owner-only `user_private_profiles`
    try {
      await Supabase.instance.client.from('user_private_profiles').upsert(
        <String, dynamic>{
          'user_id': authUser.id,
          'phone': p.phone.trim(),
          'email': p.email.trim(),
          'region': p.region.trim(),
          'district': p.district.trim(),
          'street_address': p.streetAddress.trim(),
          'passport_or_pinfl': p.passportOrPinfl.trim(),
          'birth_date': p.birthDate.trim(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        onConflict: 'user_id',
      );
    } catch (_) {}

    // 2. Store PUBLIC professional fields in `public_advocate_directory` (for advocates)
    if (p.roleType == UserRole.advokat) {
      try {
        await Supabase.instance.client.from('public_advocate_directory').upsert(
          <String, dynamic>{
            'id': authUser.id,
            'full_name': p.displayName.trim(),
            'region': p.region.trim(),
            'specialization': p.lawyerSpecialization.trim(),
            'license_number': p.lawyerLicenseNumber.trim(),
            'experience_years': p.lawyerExperienceYears > 0
                ? p.lawyerExperienceYears
                : 0,
            'bio': p.lawyerBio.trim(),
            'birth_date': p.birthDate.trim(),
            if (avatarB64.isNotEmpty) 'avatar_base64': avatarB64,
            'is_online': true,
            'last_seen_at': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          onConflict: 'id',
        );
      } catch (_) {}
    }

    // 3. Keep ONLY non-private public fields in `profiles.public_key` (NO passport/street/district!)
    env['advocate_profile'] = <String, dynamic>{
      'full_name': p.displayName.trim(),
      'region': p.region.trim(),
      'birth_date': p.birthDate.trim(),
      'specialization': p.lawyerSpecialization.trim(),
      'license_number': p.lawyerLicenseNumber.trim(),
      'experience_years': p.lawyerExperienceYears > 0
          ? p.lawyerExperienceYears
          : 0,
      'bio': p.lawyerBio.trim(),
      if (avatarB64.isNotEmpty) 'avatar_base64': avatarB64,
    };
    if (p.birthDate.trim().isNotEmpty) {
      env['birth_date'] = p.birthDate.trim();
    }
    final newPubKey = _YanE2eeCryptoEngine.encodeProfileEnvelope(
      existingPubKey,
      env,
    );

    final baseUpdate = <String, dynamic>{
      'public_key': newPubKey,
      if (p.displayName.trim().isNotEmpty) 'full_name': p.displayName.trim(),
    };
    await Supabase.instance.client
        .from('profiles')
        .update(baseUpdate)
        .eq('id', authUser.id);

    // Best-effort update of dedicated columns if they exist in `profiles`
    try {
      await Supabase.instance.client
          .from('profiles')
          .update(<String, dynamic>{
            'phone': p.phone.trim(),
            'region': p.region.trim(),
            'specialization': p.lawyerSpecialization.trim(),
            'license_number': p.lawyerLicenseNumber.trim(),
            'experience_years': p.lawyerExperienceYears,
            'bio': p.lawyerBio.trim(),
          })
          .eq('id', authUser.id);
    } catch (_) {
      // Envelope already persisted safely above even if optional columns are absent
    }

    // Immediately update in-memory directory cache so changes reflect right away
    final currentList = YanRoleDataCatalog.registeredLawyers.value;
    final updatedList = currentList.map((item) {
      if (YanRoleDataCatalog.isSameParticipant(item.id, authUser.id)) {
        return LawyerDirectoryProfile(
          id: item.id,
          fullName: p.displayName.trim().isNotEmpty
              ? p.displayName.trim()
              : item.fullName,
          title: item.title,
          region: p.region.trim(),
          specialization: p.lawyerSpecialization.trim(),
          experienceYears: p.lawyerExperienceYears > 0
              ? p.lawyerExperienceYears
              : 0,
          rating: item.rating,
          feedbackCount: item.feedbackCount,
          wonCasesCount: item.wonCasesCount,
          consultationPriceUzs: item.consultationPriceUzs,
          contractMonthlyNote: item.contractMonthlyNote,
          licenseNumber: p.lawyerLicenseNumber.trim(),
          phone: p.phone.trim() == '+998' ? '' : p.phone.trim(),
          assistantName: item.assistantName,
          assistantRole: item.assistantRole,
          assistantPhone: item.assistantPhone,
          bio: p.lawyerBio.trim(),
          feedbacks: item.feedbacks,
          isVerifiedPartner: item.isVerifiedPartner,
          avatarBase64: avatarB64.isNotEmpty ? avatarB64 : item.avatarBase64,
          avatarUrl: item.avatarUrl,
        );
      }
      return item;
    }).toList();
    YanRoleDataCatalog.registeredLawyers.value = updatedList;
  } catch (_) {}
}

Future<void> setCurrentUserPresenceOffline() async {
  try {
    await _YanE2eeCryptoEngine.updateMyProfileE2eeEnvelope(isOnline: false);
  } catch (_) {}
}

/// Fetches all officially registered advocates from Supabase `profiles` and
/// `advocate_licenses`, decodes each advocate's `public_key` profile envelope
/// (avatar photo, bio, region, specialization, license, experience, 90s online
/// presence), aggregates client ratings, and updates
/// [YanRoleDataCatalog.registeredLawyers].
Future<List<LawyerDirectoryProfile>> fetchRegisteredLawyersFromSupabase() async {
  ContractLinkRepository.instance.refreshAll();
    try {
      final byId = <String, Map<String, dynamic>>{};

      final ratingBuckets = <String, Map<String, int>>{};
      try {
        final allRows = await Supabase.instance.client
            .from('profiles')
            .select();
        for (final item in allRows) {
          final map = Map<String, dynamic>.from(item as Map);
          final id = map['id']?.toString() ?? '';
          final role = map['role']?.toString().trim().toLowerCase() ?? '';
          map['is_online'] = false;
          final pubKey = map['public_key']?.toString();
          Map<String, dynamic>? decodedEnv;
          if (pubKey != null &&
              pubKey.contains(_YanE2eeCryptoEngine._envelopeSeparator)) {
            decodedEnv = _YanE2eeCryptoEngine.decodeProfileEnvelope(pubKey);
            final envOnlineFlag = decodedEnv['is_online'] == true;
            final lastSeenStr = decodedEnv['last_seen']?.toString() ?? '';
            final lastSeenDt = DateTime.tryParse(lastSeenStr)?.toUtc();
            if (envOnlineFlag &&
                lastSeenDt != null &&
                DateTime.now().toUtc().difference(lastSeenDt).inSeconds.abs() <=
                    90) {
              map['is_online'] = true;
            }
            final advMeta = decodedEnv['advocate_profile'];
            if (advMeta is Map) {
              for (final k in const <String>[
                'full_name',
                'phone',
                'region',
                'specialization',
                'license_number',
                'bio',
                'avatar_base64',
                'avatar_url',
                'birth_date',
              ]) {
                final val = (advMeta[k]?.toString() ?? '').trim();
                if (val.isNotEmpty) {
                  map[k] = val;
                }
              }
              final expRaw = advMeta['experience_years'];
              if (expRaw is num && expRaw.toInt() > 0) {
                map['experience_years'] = expRaw.toInt();
              } else {
                final parsedExp = int.tryParse((expRaw?.toString() ?? '').trim()) ?? 0;
                if (parsedExp > 0) map['experience_years'] = parsedExp;
              }
            }
          }
          if (id.isNotEmpty && (role == 'advocate' || role == 'advokat')) {
            byId[id] = map;
          }
          if (decodedEnv != null) {
            final env = decodedEnv;
            final rawRatings = env['advocate_ratings'];
            if (rawRatings is List) {
              for (final r in rawRatings) {
                if (r is Map) {
                  final advId = r['advocate_id']?.toString() ?? '';
                  final stars = (r['stars'] as num?)?.toInt() ?? 0;
                  if (advId.isNotEmpty && stars >= 1 && stars <= 5) {
                    final ratingId = r['ariza_id']?.toString().trim() ?? '';
                    final uniqueKey = ratingId.isEmpty
                        ? '${map['id']}:legacy:${ratingBuckets.length}:${stars}'
                        : ratingId;
                    ratingBuckets
                        .putIfAbsent(
                          _YanE2eeCryptoEngine.normalizeParticipantId(advId),
                          () => <String, int>{},
                        )
                        .putIfAbsent(uniqueKey, () => stars);
                  }
                }
              }
            }
          }
        }
      } catch (_) {}

      final verifiedAdvocateIds = <String>{};
      var hasVerifiedSource = false;
      try {
        List<dynamic> licRows;
        try {
          licRows = await Supabase.instance.client
              .from('verified_advocates_public')
              .select('advocate_id, full_name, stir_number, verification_status');
          hasVerifiedSource = true;
        } catch (_) {
          licRows = await Supabase.instance.client
              .from('advocate_licenses')
              .select('advocate_id, full_name, stir_number, verification_status')
              .inFilter('verification_status', <String>['verified', 'approved']);
          hasVerifiedSource = true;
        }

        for (final item in licRows) {
          final map = Map<String, dynamic>.from(item as Map);
          final id = map['advocate_id']?.toString() ?? map['id']?.toString() ?? '';
          final st = (map['verification_status']?.toString() ?? '').trim().toLowerCase();
          if (id.isNotEmpty && (st == 'verified' || st == 'approved')) {
            verifiedAdvocateIds.add(id);
            final existing = byId[id] ?? <String, dynamic>{'id': id};
            if ((existing['full_name']?.toString() ?? '').trim().isEmpty &&
                (map['full_name']?.toString() ?? '').trim().isNotEmpty) {
              existing['full_name'] = map['full_name'];
            }
            if ((map['stir_number']?.toString() ?? '').trim().isNotEmpty) {
              existing['license_number'] = 'STIR: ${map['stir_number']}';
            }
            byId[id] = existing;
          }
        }
      } catch (_) {}

      // Exclude unverified (pending / rejected) self-registered advocates from Advokatxona
      final visibleAdvocates = hasVerifiedSource
          ? byId.entries
              .where((e) => verifiedAdvocateIds.contains(e.key))
              .map((e) => e.value)
          : byId.values;

      final parsed = visibleAdvocates.map((map) {
        final base = LawyerDirectoryProfile.fromSupabaseMap(map);
        final normId = _YanE2eeCryptoEngine.normalizeParticipantId(base.id);
        final starsList = ratingBuckets[normId];
        if (starsList != null && starsList.isNotEmpty) {
          final baseSum = base.rating * base.feedbackCount;
          final addedSum = starsList.values.fold<int>(0, (a, b) => a + b);
          final totalCount = base.feedbackCount + starsList.length;
          final avg = (baseSum + addedSum) / totalCount;
          return base.copyWith(
            rating: double.parse(avg.toStringAsFixed(2)),
            feedbackCount: totalCount,
          );
        }
        return base;
      }).toList();
      YanRoleDataCatalog.registeredLawyers.value = parsed;

      final currentUser = Supabase.instance.client.auth.currentUser;
      if (currentUser != null) {
        try {
          final contracts = await Supabase.instance.client
              .from('contracts')
              .select()
              .eq('client_id', currentUser.id)
              .limit(1);
          if (contracts.isNotEmpty) {
            final c = contracts.first;
            final advId = c['advocate_id']?.toString();
            if (advId != null && advId.isNotEmpty) {
              userProfile.value = userProfile.value.copyWith(
                contractedLawyerId: advId,
              );
            }
          }
        } catch (_) {}
      }
    } catch (_) {
    // Keep current list on network error
  }
  return YanRoleDataCatalog.registeredLawyers.value;
}


/// Opens the full scrollable Privacy Policy or Terms of Service sheet
/// (including non-government disclaimer and account deletion details).
Future<void> showYanLegalDocumentSheet(
  BuildContext context, {
  required bool isPrivacyPolicy,
}) async {
  final title = isPrivacyPolicy ? 'Maxfiylik siyosati' : 'Foydalanish shartlari';
  final body = isPrivacyPolicy
      ? 'YAN360 (com.yan360.app) — «YAN LEGAL FIRM» MChJ\n'
          'Oxirgi yangilanish: 13.12.2026\n\n'
          'DAVLAT ORGANLARIGA ALOQADOR EMASLIK HAQIDA OGOHLANTIRISH:\n'
          'YAN360 xususiy LegalTech platformasi bo‘lib, O‘zbekiston Respublikasining hech qanday davlat organi, sudi yoki vazirligi bilan bog‘liq emas.\n\n'
          '1. Yig‘iladigan ma’lumotlar:\n'
          '• Hisob ma’lumotlari: ism-familiya, telefon raqami (+998), rol (mijoz, advokat, yordamchi).\n'
          '• Advokatlar uchun: STIR (INN), litsenziya va guvohnoma rasmlari.\n'
          '• Ish jildi va arizalar: foydalanuvchi kiritgan hujjatlar, shartnomalar va sud sanalari.\n'
          '• Shifrlangan chat va qo‘ng‘iroqlar: yozishmalar va fayllar End-to-End (X25519 + ChaCha20-Poly1305) shifrlanadi. Audio/video qo‘ng‘iroqlar (WebRTC) real vaqtda ishlaydi va serverda yozib olinmaydi.\n'
          '• Texnik ma’lumotlar: push-bildirishnomalar uchun qurilma FCM tokeni.\n\n'
          '2. Uchinchi tomon infratuzilmasi:\n'
          '• Supabase (ma’lumotlar bazasi va fayl saqlash), Google Firebase (push-bildirishnomalar), Metered.ca (WebRTC TURN ulanish), Eskiz.uz (SMS tasdiqlash).\n'
          '• Ma’lumotlaringiz reklama maqsadida sotilmaydi va uchinchi shaxslarga berilmaydi.\n\n'
          '3. Hisobni va ma’lumotlarni o‘chirish:\n'
          'Ilova ichida Profil → Hisobni o‘chirish bo‘limi orqali istalgan vaqtda hisobingizni butunlay o‘chirishingiz mumkin.\n\n'
          'Aloqa: huquqda@gmail.com (YAN LEGAL FIRM MChJ, Toshkent)'
      : 'YAN360 (com.yan360.app) — «YAN LEGAL FIRM» MChJ\n'
          'Oxirgi yangilanish: 13.12.2026\n\n'
          'MUHIM ESLATMA:\n'
          'YAN360 — «YAN LEGAL FIRM» MChJ tomonidan boshqariladigan xususiy platforma bo‘lib, davlat organi yoki sud muassasasi emas.\n\n'
          '1. Ro‘yxatdan o‘tish va xavfsizlik:\n'
          '• Foydalanuvchi o‘ziga tegishli haqiqiy telefon raqami va aniq ma’lumotlarni kiritishi shart.\n'
          '• Hisob paroli hamda shifrlangan yozishmalarni tiklash uchun o‘rnatilgan 6 raqamli PIN-kodni sir saqlash foydalanuvchi zimmasidadir.\n\n'
          '2. Advokatlar mas’uliyati:\n'
          '• Advokat sifatida ro‘yxatdan o‘tuvchi shaxslar O‘zbekiston Respublikasi qonunchiligiga muvofiq amaldagi litsenziyaga ega bo‘lishi shart.\n\n'
          '3. Hujjat loyihalari:\n'
          '• Avtomatik shakllantirilgan ariza va hujjat loyihalari foydalanuvchi kiritgan ma’lumotlarga asoslanadi; sudga topshirishdan oldin ularni tekshirish tavsiya etiladi.\n\n'
          '4. Taqiqlangan harakatlar:\n'
          '• Platformadan noqonuniy maqsadlarda yoki tizim xavfsizligini buzish uchun foydalanish taqiqlanadi.\n\n'
          'Aloqa: huquqda@gmail.com (YAN LEGAL FIRM MChJ, Toshkent)';

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.92,
        expand: false,
        builder: (_, scrollController) {
          return Container(
            decoration: const BoxDecoration(
              color: YanColors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: <Widget>[
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: YanColors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            color: YanColors.primaryNavy,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        icon: const Icon(
                          CupertinoIcons.xmark_circle_fill,
                          color: YanColors.subtleText,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: YanColors.border),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                    child: Text(
                      body,
                      style: const TextStyle(
                        color: YanColors.primaryNavy,
                        fontSize: 13.8,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}