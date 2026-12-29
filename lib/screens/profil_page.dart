import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../main.dart';
import '../services/alimony_claim_document_service.dart';
import '../services/contract_link_service.dart';
import '../services/e2ee_service.dart';
import '../services/push_notification_service.dart';
import '../shared/profile_widgets.dart';
import '../shared/user_profile.dart';
import 'services/lawyer_draft_request_page.dart';

export '../shared/user_profile.dart';

class ProfilPage extends StatefulWidget {
  const ProfilPage({super.key, this.onOpenAdvokatxona});

  final VoidCallback? onOpenAdvokatxona;

  @override
  State<ProfilPage> createState() => _ProfilPageState();
}

class _ProfilPageState extends State<ProfilPage> {
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    GeneratedDocumentRepository.instance.reload();
    ActivityHistoryRepository.instance.ensureInitialized();
  }

  Future<void> _pickAvatarImage(UserProfileData profile) async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 320,
        maxHeight: 320,
        imageQuality: 72,
      );
      if (picked != null) {
        final file = File(picked.path);
        String b64 = '';
        try {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            b64 = base64Encode(bytes);
          }
        } catch (_) {}
        final updated = profile.copyWith(
          avatarFile: file,
          avatarBase64: b64.isNotEmpty ? b64 : profile.avatarBase64,
        );
        userProfile.value = updated;
        await syncCurrentUserProfileToSupabase(updated);
        await ActivityHistoryRepository.instance.record(
          title: 'Guvohnoma fotosurati yangilandi',
          description:
              'YAN360 shaxsiy yuridik guvohnomasi uchun yangi rasm o‘rnatildi',
          category: ActivityCategory.profile,
          statusLabel: 'Saqlandi',
        );
      }
    } catch (_) {
      // Ignore cancel
    }
  }

  void _openAvatarViewer(UserProfileData profile) {
    if (profile.avatarFile != null) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FullScreenPhotoPage(file: profile.avatarFile!),
        ),
      );
    } else {
      _pickAvatarImage(profile);
    }
  }

  void _copyToClipboard(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: YanColors.primaryNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Text(
          '$label nusxalandi: $value',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  int _countWords(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  }

  void _showEditProfileSheet(UserProfileData profile) {
    final isAdvocate =
        profile.roleType == UserRole.advokat ||
        profile.roleType == UserRole.yordamchi;
    final nameCtrl = TextEditingController(text: profile.displayName);
    final phoneCtrl = TextEditingController(text: profile.phone);
    final emailCtrl = TextEditingController(text: profile.email);
    String selectedRegion = profile.region.trim();
    String selectedBirthDate = profile.birthDate.trim();
    final districtCtrl = TextEditingController(text: profile.district);
    final streetCtrl = TextEditingController(text: profile.streetAddress);
    final pinflCtrl = TextEditingController(
      text: profile.passportOrPinfl.trim(),
    );
    final initialSpecs = profile.lawyerSpecialization
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final selectedSpecs = <String>{...initialSpecs};
    final licenseCtrl = TextEditingController(
      text: profile.lawyerLicenseNumber.trim(),
    );
    final expCtrl = TextEditingController(
      text: profile.lawyerExperienceYears > 0
          ? '${profile.lawyerExperienceYears}'
          : '',
    );
    final bioCtrl = TextEditingController(
      text: profile.lawyerBio.trim(),
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final bioWords = _countWords(bioCtrl.text);
            final bioTooLong = bioWords > 100;

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.90,
              ),
              padding: EdgeInsets.fromLTRB(20, 16, 20, 22 + bottomInset),
              decoration: BoxDecoration(
                color: YanColors.background,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
                border: Border.all(color: YanColors.border),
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
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: YanColors.border,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        isAdvocate
                            ? 'Advokat Profili va Rekvizitlarni Tahrirlash'
                            : 'Shaxsiy Guvohnoma va Rekvizitlarni Tahrirlash',
                        style: const TextStyle(
                          color: YanColors.primaryNavy,
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _ProfileInputField(label: 'F.I.Sh.', controller: nameCtrl),
                      const SizedBox(height: 9),
                      _ProfileInputField(
                        label: 'Telefon raqami',
                        controller: phoneCtrl,
                        placeholder: '+998 90 123 45 67',
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 9),
                      const Text(
                        'Viloyat / Hudud',
                        style: TextStyle(
                          color: YanColors.mutedText,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: YanRoleDataCatalog.selectableRegions.map((reg) {
                          final active = selectedRegion == reg;
                          return GestureDetector(
                            onTap: () => setModalState(
                              () => selectedRegion = active ? '' : reg,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? YanColors.primaryBlue
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: active
                                      ? YanColors.primaryBlue
                                      : YanColors.border,
                                ),
                              ),
                              child: Text(
                                reg,
                                style: TextStyle(
                                  color: active
                                      ? Colors.white
                                      : YanColors.primaryNavy,
                                  fontSize: 11.8,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      if (isAdvocate) ...<Widget>[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F9FF),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFCFE2FF)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Row(
                                children: <Widget>[
                                  Icon(
                                    CupertinoIcons.briefcase_fill,
                                    size: 16,
                                    color: YanColors.primaryBlue,
                                  ),
                                  SizedBox(width: 7),
                                  Text(
                                    'Advokat profili ma’lumotlari (mijozlarga ko‘rinadi)',
                                    style: TextStyle(
                                      color: YanColors.primaryNavy,
                                      fontSize: 12.6,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'Mutaxassisligi (bir yoki bir nechta tanlang)',
                                style: TextStyle(
                                  color: YanColors.mutedText,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: YanRoleDataCatalog
                                    .advocateSpecializations
                                    .map((spec) {
                                  final active = selectedSpecs.contains(spec);
                                  return GestureDetector(
                                    onTap: () => setModalState(() {
                                      if (spec == 'Barcha sohalar') {
                                        if (active) {
                                          selectedSpecs.remove(spec);
                                        } else {
                                          selectedSpecs
                                            ..clear()
                                            ..add('Barcha sohalar');
                                        }
                                      } else {
                                        selectedSpecs.remove('Barcha sohalar');
                                        if (active) {
                                          selectedSpecs.remove(spec);
                                        } else {
                                          selectedSpecs.add(spec);
                                        }
                                      }
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? YanColors.primaryBlue
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: active
                                              ? YanColors.primaryBlue
                                              : YanColors.border,
                                        ),
                                      ),
                                      child: Text(
                                        spec,
                                        style: TextStyle(
                                          color: active
                                              ? Colors.white
                                              : YanColors.primaryNavy,
                                          fontSize: 11.8,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 9),
                              _ProfileInputField(
                                label: 'Litsenziya raqami',
                                controller: licenseCtrl,
                                placeholder: 'Masalan: № 001245 yoki STIR',
                              ),
                              const SizedBox(height: 9),
                              _ProfileInputField(
                                label: 'Ish tajribasi (yil)',
                                controller: expCtrl,
                                placeholder: 'Masalan: 5',
                                keyboardType: TextInputType.number,
                              ),
                              const SizedBox(height: 9),
                              Row(
                                children: <Widget>[
                                  const Expanded(
                                    child: Text(
                                      'Advokat haqida (100 so‘zgacha)',
                                      style: TextStyle(
                                        color: YanColors.mutedText,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: bioTooLong
                                          ? const Color(0xFFFEE2E2)
                                          : const Color(0xFFEAF5FF),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '$bioWords / 100 so‘z',
                                      style: TextStyle(
                                        color: bioTooLong
                                            ? YanColors.destructiveRed
                                            : YanColors.primaryBlue,
                                        fontSize: 10.8,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              CupertinoTextField(
                                controller: bioCtrl,
                                maxLines: 4,
                                minLines: 3,
                                placeholder:
                                    'Tajribangiz, asosiy yo‘nalishlaringiz va mijozlarga qanday yordam berishingiz haqida qisqacha yozing...',
                                placeholderStyle: const TextStyle(
                                  color: YanColors.subtleText,
                                  fontSize: 13,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 11,
                                ),
                                style: const TextStyle(
                                  color: YanColors.primaryNavy,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  height: 1.4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: bioTooLong
                                        ? YanColors.destructiveRed
                                        : YanColors.border,
                                  ),
                                ),
                                onChanged: (_) => setModalState(() {}),
                              ),
                              if (bioTooLong)
                                const Padding(
                                  padding: EdgeInsets.only(top: 5),
                                  child: Text(
                                    'Advokat haqidagi matn 100 so‘zdan oshmasligi kerak.',
                                    style: TextStyle(
                                      color: YanColors.destructiveRed,
                                      fontSize: 11.2,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      const SizedBox(height: 9),
                      const Text(
                        'Tug‘ilgan sana',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: YanColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: () async {
                          DateTime initial = DateTime(1995, 1, 1);
                          final parts = selectedBirthDate.split('.');
                          if (parts.length == 3) {
                            final d = int.tryParse(parts[0]);
                            final m = int.tryParse(parts[1]);
                            final y = int.tryParse(parts[2]);
                            if (d != null && m != null && y != null && y >= 1930) {
                              initial = DateTime(y, m, d);
                            }
                          }
                          final picked = await showDatePicker(
                            context: sheetContext,
                            initialDate: initial,
                            firstDate: DateTime(1930),
                            lastDate: DateTime.now(),
                            builder: (ctx, child) => Theme(
                              data: Theme.of(ctx).copyWith(
                                colorScheme: const ColorScheme.light(
                                  primary: Color(0xFF1677D2),
                                  onPrimary: Colors.white,
                                  surface: Colors.white,
                                  onSurface: Color(0xFF102B50),
                                ),
                              ),
                              child: child!,
                            ),
                          );
                          if (picked != null) {
                            final dd = picked.day.toString().padLeft(2, '0');
                            final mm = picked.month.toString().padLeft(2, '0');
                            setModalState(
                              () => selectedBirthDate = '$dd.$mm.${picked.year}',
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: YanColors.border),
                          ),
                          child: Row(
                            children: <Widget>[
                              const Icon(
                                Icons.cake_outlined,
                                size: 18,
                                color: Color(0xFF1677D2),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  selectedBirthDate.isEmpty
                                      ? 'Sanani tanlang (KK.OO.YYYY)'
                                      : selectedBirthDate,
                                  style: TextStyle(
                                    fontSize: 13.8,
                                    fontWeight: selectedBirthDate.isEmpty
                                        ? FontWeight.w500
                                        : FontWeight.w700,
                                    color: selectedBirthDate.isEmpty
                                        ? YanColors.mutedText
                                        : YanColors.primaryNavy,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.calendar_today_outlined,
                                size: 16,
                                color: YanColors.mutedText,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 9),
                      _ProfileInputField(
                        label: 'Pasport seriya va raqami / JSHSHIR',
                        controller: pinflCtrl,
                      ),
                      const SizedBox(height: 9),
                      _ProfileInputField(
                        label: 'Elektron pochta manzili',
                        controller: emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 9),
                      _ProfileInputField(label: 'Tuman', controller: districtCtrl),
                      const SizedBox(height: 9),
                      _ProfileInputField(
                        label: 'Mahalla va uy manzili',
                        controller: streetCtrl,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: LiquidActionButton(
                              label: 'Bekor qilish',
                              icon: CupertinoIcons.xmark,
                              isPrimary: false,
                              onPressed: () => Navigator.pop(sheetContext),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: LiquidActionButton(
                              label: 'Saqlash',
                              icon: CupertinoIcons.checkmark_alt,
                              onPressed: () async {
                                if (isAdvocate && _countWords(bioCtrl.text) > 100) {
                                  setModalState(() {});
                                  return;
                                }
                                final rawPinfl = pinflCtrl.text.trim();
                                final parsedExp =
                                    int.tryParse(expCtrl.text.trim()) ?? 0;
                                final updated = profile.copyWith(
                                  displayName: nameCtrl.text.trim(),
                                  phone: phoneCtrl.text.trim(),
                                  email: emailCtrl.text.trim(),
                                  region: selectedRegion,
                                  district: districtCtrl.text.trim(),
                                  streetAddress: streetCtrl.text.trim(),
                                  passportOrPinfl: rawPinfl,
                                  birthDate: selectedBirthDate,
                                  lawyerSpecialization: isAdvocate
                                      ? selectedSpecs.join(', ')
                                      : profile.lawyerSpecialization,
                                  lawyerLicenseNumber: isAdvocate
                                      ? licenseCtrl.text.trim()
                                      : profile.lawyerLicenseNumber,
                                  lawyerExperienceYears: isAdvocate
                                      ? (parsedExp > 0 ? parsedExp : 0)
                                      : profile.lawyerExperienceYears,
                                  lawyerBio: isAdvocate
                                      ? bioCtrl.text.trim()
                                      : profile.lawyerBio,
                                );

                                // Enforce strict 1-person = 1-profile rule on JShShIR
                                final dupErr =
                                    await syncCurrentUserProfileStrict(updated);
                                if (dupErr != null) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        behavior: SnackBarBehavior.floating,
                                        backgroundColor: const Color(0xFFD83D3D),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        content: Text(
                                          dupErr,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        duration: const Duration(seconds: 4),
                                      ),
                                    );
                                  }
                                  return;
                                }

                                userProfile.value = updated;
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      behavior: SnackBarBehavior.floating,
                                      backgroundColor: YanColors.primaryNavy,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      content: const Text(
                                        'Profil ma’lumotlari saqlandi',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                }
                              },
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
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UserProfileData>(
      valueListenable: userProfile,
      builder: (context, profile, _) {
        return ValueListenableBuilder<List<GeneratedDocument>>(
          valueListenable: GeneratedDocumentRepository.instance.documents,
          builder: (context, generatedDocs, _) {
            return ValueListenableBuilder<List<ActivityEntry>>(
              valueListenable: ActivityHistoryRepository.instance.entries,
              builder: (context, historyEntries, _) {
                final isAdvocate =
                    profile.roleType == UserRole.advokat ||
                    profile.roleType == UserRole.yordamchi;
                final docxCount = generatedDocs.isNotEmpty
                    ? generatedDocs.length
                    : profile.savedDocuments;
                final authId =
                    Supabase.instance.client.auth.currentUser?.id ?? '';
                final activeClientsCount = ContractLinkRepository
                    .instance
                    .links
                    .value
                    .where(
                      (l) =>
                          l.isActive &&
                          ((authId.isNotEmpty &&
                                  YanRoleDataCatalog.isSameParticipant(
                                    l.advocateId,
                                    authId,
                                  )) ||
                              (profile.clientId.isNotEmpty &&
                                  YanRoleDataCatalog.isSameParticipant(
                                    l.advocateId,
                                    profile.clientId,
                                  ))),
                    )
                    .length;
                final advocateCasesCount = YanRoleDataCatalog
                    .arizaOrders
                    .value
                    .where(
                      (o) =>
                          (authId.isNotEmpty &&
                              YanRoleDataCatalog.isSameParticipant(
                                o.advocateId,
                                authId,
                              )) ||
                          (profile.clientId.isNotEmpty &&
                              YanRoleDataCatalog.isSameParticipant(
                                o.advocateId,
                                profile.clientId,
                              )),
                    )
                    .length;

                return CustomScrollView(
                  key: const ValueKey<String>('profile-page'),
                  physics: const BouncingScrollPhysics(),
                  slivers: <Widget>[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(18, 6, 18, 118),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate(<Widget>[
                          // Shared YAN360 Header
                          _ProfileTopHeader(
                            profile: profile,
                            onEditTap: () => _showEditProfileSheet(profile),
                          ),
                          const SizedBox(height: 14),

                          // 1. Role-Specific YAN360ID Card (Deep Royal Blue for Advocate / Light Ice Blue for User) + Edit Button
                          _YanPassportIdCard(
                            profile: profile,
                            onPhotoTap: () => _openAvatarViewer(profile),
                            onCameraTap: () => _pickAvatarImage(profile),
                            onCopyField: _copyToClipboard,
                            onEditTap: () => _showEditProfileSheet(profile),
                          ),
                          const SizedBox(height: 14),

                          // 2. Role-Aware Completeness & Dynamic Activity Stats
                          _ProfileReadinessAndStatsCard(
                            profile: profile,
                            isAdvocate: isAdvocate,
                            stat1Count: docxCount,
                            stat2Count: isAdvocate
                                ? activeClientsCount
                                : profile.activeApplications,
                            stat3Count: isAdvocate
                                ? (advocateCasesCount > 0
                                      ? advocateCasesCount
                                      : historyEntries.length)
                                : historyEntries.length,
                            onEditTap: () => _showEditProfileSheet(profile),
                          ),
                          const SizedBox(height: 18),

                          if (isAdvocate) ...<Widget>[
                            // 3A. Advocate Professional Information List
                            const _SectionHeaderRow(
                              title: 'Advokat profili ma’lumotlari',
                              badgeText: 'Kabinet',
                              icon: CupertinoIcons.briefcase_fill,
                            ),
                            const SizedBox(height: 10),
                            _AdvocateProfessionalMenuCard(
                              profile: profile,
                              activeClientsCount: activeClientsCount,
                              casesCount: advocateCasesCount > 0
                                  ? advocateCasesCount
                                  : historyEntries.length,
                              onEditTap: () => _showEditProfileSheet(profile),
                            ),
                            const SizedBox(height: 18),
                          ],

                          // 3B. Personal Legal Information (Masked Passport / JSHSHIR)
                          const _SectionHeaderRow(
                            title: 'Shaxsiy yuridik rekvizitlar',
                            badgeText: 'Arizalar uchun',
                            icon: CupertinoIcons.doc_person_fill,
                          ),
                          const SizedBox(height: 10),
                          _CredentialsDetailCard(
                            profile: profile,
                            onCopy: _copyToClipboard,
                            onEditTap: () => _showEditProfileSheet(profile),
                          ),
                          const SizedBox(height: 18),

                          // 5. Mening xizmatlarim va xavfsizlik
                          const _SectionHeaderRow(
                            title: 'Mening xizmatlarim va kabinetim',
                            badgeText: 'Jonli holat',
                            icon: CupertinoIcons.shield_lefthalf_fill,
                          ),
                          const SizedBox(height: 10),
                          LiquidGlassWindow(
                            padding: const EdgeInsets.all(15),
                            child: Column(
                              children: <Widget>[
                                if (!isAdvocate) ...<Widget>[
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: LiquidActionButton(
                                          label: 'Ariza yozdirish',
                                          icon: CupertinoIcons.doc_text_fill,
                                          isPrimary: false,
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    const LawyerDraftRequestPage(),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: LiquidActionButton(
                                          label: 'Advokat yollash',
                                          icon: CupertinoIcons.briefcase_fill,
                                          onPressed: () {
                                            widget.onOpenAdvokatxona?.call();
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: LiquidActionButton(
                                        label: 'Rasmni yangilash',
                                        icon: CupertinoIcons.camera_fill,
                                        isNeutral: true,
                                        onPressed: () =>
                                            _pickAvatarImage(profile),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: LiquidActionButton(
                                        label: 'Hisobdan chiqish',
                                        icon: CupertinoIcons.square_arrow_right,
                                        isDestructive: true,
                                        onPressed: () => _confirmAndSignOut(),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  child: TextButton.icon(
                                    onPressed: _startChangePasswordFlow,
                                    style: TextButton.styleFrom(
                                      foregroundColor: YanColors.primaryBlue,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 11,
                                        horizontal: 14,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(13),
                                        side: BorderSide(
                                          color: YanColors.primaryBlue
                                              .withValues(alpha: 0.28),
                                        ),
                                      ),
                                      backgroundColor: YanColors.lightBlue,
                                    ),
                                    icon: const Icon(
                                      CupertinoIcons.lock_rotation,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Parolni o‘zgartirish',
                                      style: TextStyle(
                                        fontSize: 13.2,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: TextButton.icon(
                                    onPressed: _startDeleteAccountFlow,
                                    style: TextButton.styleFrom(
                                      foregroundColor: const Color(0xFFDC2626),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 11,
                                        horizontal: 14,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(13),
                                        side: BorderSide(
                                          color: const Color(0xFFDC2626)
                                              .withValues(alpha: 0.25),
                                        ),
                                      ),
                                      backgroundColor: const Color(0xFFFEF2F2),
                                    ),
                                    icon: const Icon(
                                      CupertinoIcons.trash,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Hisobni o‘chirish',
                                      style: TextStyle(
                                        fontSize: 13.2,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    TextButton(
                                      onPressed: () =>
                                          showYanLegalDocumentSheet(
                                        context,
                                        isPrivacyPolicy: true,
                                      ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Maxfiylik siyosati',
                                        style: TextStyle(
                                          fontSize: 12.2,
                                          fontWeight: FontWeight.w600,
                                          color: YanColors.primaryBlue,
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      '  •  ',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: YanColors.subtleText,
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          showYanLegalDocumentSheet(
                                        context,
                                        isPrivacyPolicy: false,
                                      ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Foydalanish shartlari',
                                        style: TextStyle(
                                          fontSize: 12.2,
                                          fontWeight: FontWeight.w600,
                                          color: YanColors.primaryBlue,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  /// Step 1 of 2: Show clear irreversible-deletion reminder before asking for password.
  Future<void> _confirmAndSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Hisobdan chiqish',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: YanColors.primaryNavy,
          ),
        ),
        content: const Text(
          'Haqiqatdan ham hisobdan chiqmoqchimisiz?',
          style: TextStyle(fontSize: 14, height: 1.4),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(
              'Yo‘q',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            child: const Text(
              'Ha',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await YanSingleDeviceGuard.instance.clearActiveDeviceSession();
      await YanLocalSessionStore.clearSavedPin();
    } catch (_) {}
    await setCurrentUserPresenceOffline();
    try {
      await PushNotificationService.instance.clearCurrentUserToken();
    } catch (_) {}
    E2eeService.instance.clearSessionCache();
    YanUnreadChatTracker.instance.clearAll();
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {
      try {
        await Supabase.instance.client.auth.signOut();
      } catch (_) {}
    }
    userProfile.value = const UserProfileData();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const IntroScreen()),
      (_) => false,
    );
  }

  Future<void> _startChangePasswordFlow() async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Parolni o‘zgartirish uchun avval tizimga kiring.'),
        ),
      );
      return;
    }

    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ChangePasswordDialog(),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF16A36A),
          content: Text('Hisob paroli muvaffaqiyatli o‘zgartirildi!'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _startDeleteAccountFlow() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hisobni o‘chirish uchun avval tizimga kiring.'),
        ),
      );
      return;
    }

    final shouldProceed = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return CupertinoAlertDialog(
          title: const Text('Hisobni o‘chirish'),
          content: const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'Diqqat! Hisobingizni o‘chirsangiz, quyidagi ma’lumotlar butunlay o‘chirib tashlanadi:\n\n'
              '• Shaxsiy profil va telefon raqami bog‘lanishi\n'
              '• Shifrlangan yozishmalar kaliti va 6 raqamli PIN-zaxira\n'
              '• Bildirishnomalar va qurilma ulanishlari\n\n'
              'Bu amalni ortga qaytarib bo‘lmaydi. Davom etishni xohlaysizmi?',
              textAlign: TextAlign.left,
            ),
          ),
          actions: <Widget>[
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Bekor qilish'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Davom etish'),
            ),
          ],
        );
      },
    );

    if (shouldProceed != true || !mounted) return;

    // Step 2 of 2: Verify the user's current password & execute server-side deletion
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DeleteAccountPasswordDialog(),
    );

    if (deleted != true || !mounted) return;

    // Local cleanup after server confirmed permanent deletion
    YanUnreadChatTracker.instance.clearAll();
    await setCurrentUserPresenceOffline();
    try {
      await PushNotificationService.instance.clearCurrentUserToken();
    } catch (_) {}
    await E2eeService.instance.deleteLocalPrivateKeyForUser(user.id);
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}

    userProfile.value = const UserProfileData();
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const IntroScreen()),
      (_) => false,
    );
    messenger.showSnackBar(
      const SnackBar(
        backgroundColor: YanColors.primaryNavy,
        content: Text(
          'Hisobingiz va shaxsiy ma’lumotlaringiz butunlay o‘chirildi.',
        ),
      ),
    );
  }
}

class _ProfileTopHeader extends StatelessWidget {
  const _ProfileTopHeader({
    required this.profile,
    required this.onEditTap,
  });

  final UserProfileData profile;
  final VoidCallback onEditTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 38,
          height: 38,
          child: Image.asset(
            'assets/logo.png',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'YAN360',
                style: TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                'SHAXSIY YURIDIK KABINET VA GUVOHNOMA',
                style: TextStyle(
                  color: YanColors.mutedText,
                  fontSize: 10.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                ),
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: onEditTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: YanColors.white,
              shape: BoxShape.circle,
              border: Border.all(color: YanColors.border),
            ),
            child: const Icon(
              CupertinoIcons.slider_horizontal_3,
              color: YanColors.primaryBlue,
              size: 18,
            ),
          ),
        ),
      ],
    );
  }
}

class _YanPassportIdCard extends StatelessWidget {
  const _YanPassportIdCard({
    required this.profile,
    required this.onPhotoTap,
    required this.onCameraTap,
    required this.onCopyField,
    required this.onEditTap,
  });

  final UserProfileData profile;
  final VoidCallback onPhotoTap;
  final VoidCallback onCameraTap;
  final void Function(String label, String value) onCopyField;
  final VoidCallback onEditTap;

  String _formatMemberSinceDate() {
    DateTime? created;
    try {
      final raw = Supabase.instance.client.auth.currentUser?.createdAt;
      if (raw != null && raw.trim().isNotEmpty) {
        created = DateTime.tryParse(raw)?.toLocal();
      }
    } catch (_) {}
    final dt = created ?? DateTime.now();
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    return '$dd.$mm.${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isAdvocate =
        profile.roleType == UserRole.advokat ||
        profile.roleType == UserRole.yordamchi;

    final cardGradient = isAdvocate
        ? const <Color>[
            Color(0xFF0E2C5F),
            Color(0xFF144B96),
            Color(0xFF1A6DC4),
          ]
        : const <Color>[
            Color(0xFFFFFFFF),
            Color(0xFFF3F8FF),
            Color(0xFFE5F1FF),
          ];
    final borderColor = isAdvocate
        ? const Color(0xFF3B82D6).withValues(alpha: 0.45)
        : const Color(0xFFCFE2FF);
    final titleColor = isAdvocate ? Colors.white : const Color(0xFF102B50);
    final mutedColor = isAdvocate
        ? Colors.white.withValues(alpha: 0.80)
        : const Color(0xFF64748B);
    final idColor = isAdvocate
        ? Colors.white.withValues(alpha: 0.90)
        : const Color(0xFF3B5578);

    final nameParts = profile.displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    final firstLine = nameParts.isNotEmpty
        ? nameParts.first.toUpperCase()
        : 'YAN360';
    final secondLine = nameParts.length > 1
        ? nameParts.sublist(1).join(' ').toUpperCase()
        : '';

    final shortId = formatNeutralMemberCode(
      profile.clientId,
      profile.roleType,
    );
    final memberDate = _formatMemberSinceDate();
    final licenseText = profile.lawyerLicenseNumber.trim().isNotEmpty
        ? profile.lawyerLicenseNumber.trim()
        : 'Tasdiqlangan';

    return Column(
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: cardGradient,
            ),
            border: Border.all(color: borderColor, width: 1.15),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: isAdvocate
                    ? const Color(0xFF0E2C5F).withValues(alpha: 0.22)
                    : const Color(0xFF102B50).withValues(alpha: 0.07),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: Stack(
              children: <Widget>[
                // Subtle institutional YAN360 emblem watermark
                Positioned(
                  right: -20,
                  bottom: -22,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: isAdvocate ? 0.13 : 0.07,
                      child: Image.asset(
                        'assets/logo.png',
                        width: 156,
                        height: 156,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // Top Row: Emblem + YAN360ID + ADVOKAT pill + Verification Badge
                      Row(
                        children: <Widget>[
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isAdvocate
                                  ? Colors.white.withValues(alpha: 0.16)
                                  : const Color(0xFF1677D2).withValues(
                                      alpha: 0.10,
                                    ),
                              border: Border.all(
                                color: isAdvocate
                                    ? Colors.white.withValues(alpha: 0.35)
                                    : const Color(0xFF1677D2).withValues(
                                        alpha: 0.30,
                                      ),
                              ),
                            ),
                            child: Icon(
                              Icons.balance_rounded,
                              size: 16,
                              color: isAdvocate
                                  ? Colors.white
                                  : const Color(0xFF1677D2),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Text(
                            'SHAXSIY ID',
                            style: TextStyle(
                              color: titleColor,
                              fontSize: 17.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          if (isAdvocate) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'ADVOKAT',
                                style: TextStyle(
                                  color: Color(0xFF102B50),
                                  fontSize: 9.2,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          _ProfileVerificationBadge(
                            isVerified: profile.isVerified,
                            onDarkSurface: isAdvocate,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Main Identity Row: Portrait + Name + Copyable ID + Dates/License
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          GestureDetector(
                            onTap: onPhotoTap,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                Container(
                                  width: 84,
                                  height: 98,
                                  decoration: BoxDecoration(
                                    color: isAdvocate
                                        ? Colors.white.withValues(alpha: 0.16)
                                        : const Color(0xFFEAF3FC),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: isAdvocate
                                          ? Colors.white.withValues(alpha: 0.45)
                                          : const Color(0xFFCFE2FF),
                                      width: 1.3,
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14.5),
                                    child: profile.avatarFile != null
                                        ? Image.file(
                                            profile.avatarFile!,
                                            fit: BoxFit.cover,
                                            filterQuality: FilterQuality.high,
                                          )
                                        : profile.avatarBase64.trim().isNotEmpty
                                        ? Image.memory(
                                            base64Decode(
                                              profile.avatarBase64.trim(),
                                            ),
                                            fit: BoxFit.cover,
                                            filterQuality: FilterQuality.high,
                                            errorBuilder: (_, __, ___) =>
                                                Center(
                                                  child: Text(
                                                    profile.initials,
                                                    style: TextStyle(
                                                      color: titleColor,
                                                      fontSize: 18,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                          )
                                        : Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: <Widget>[
                                              Icon(
                                                CupertinoIcons.person_fill,
                                                size: 38,
                                                color: isAdvocate
                                                    ? Colors.white.withValues(
                                                        alpha: 0.85,
                                                      )
                                                    : const Color(0xFF1677D2)
                                                          .withValues(
                                                            alpha: 0.65,
                                                          ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                profile.initials,
                                                style: TextStyle(
                                                  color: titleColor.withValues(
                                                    alpha: 0.85,
                                                  ),
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 1.0,
                                                ),
                                              ),
                                            ],
                                          ),
                                  ),
                                ),
                                Positioned(
                                  right: -4,
                                  bottom: -4,
                                  child: GestureDetector(
                                    onTap: onCameraTap,
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: const Color(0xFFDCE6F2),
                                          width: 1.2,
                                        ),
                                        boxShadow: <BoxShadow>[
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.12,
                                            ),
                                            blurRadius: 6,
                                            offset: const Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        CupertinoIcons.camera_fill,
                                        color: Color(0xFF102B50),
                                        size: 12.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  firstLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: titleColor,
                                    fontSize: 18.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.2,
                                    height: 1.15,
                                  ),
                                ),
                                if (secondLine.isNotEmpty)
                                  Row(
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          secondLine,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: titleColor,
                                            fontSize: 18.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.2,
                                            height: 1.15,
                                          ),
                                        ),
                                      ),
                                      if (isAdvocate &&
                                          profile.isVerified) ...<Widget>[
                                        const SizedBox(width: 5),
                                        const Icon(
                                          Icons.verified_rounded,
                                          size: 17,
                                          color: Color(0xFF60A5FA),
                                        ),
                                      ],
                                    ],
                                  ),
                                const SizedBox(height: 7),
                                GestureDetector(
                                  onTap: () =>
                                      onCopyField('Shaxsiy ID', shortId),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          shortId,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: idColor,
                                            fontSize: 11.8,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Icon(
                                        CupertinoIcons.doc_on_doc,
                                        size: 12,
                                        color: mutedColor,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (isAdvocate) ...<Widget>[
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.badge_outlined,
                                        size: 13,
                                        color: mutedColor,
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          'Litsenziya: $licenseText',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: titleColor.withValues(
                                              alpha: 0.95,
                                            ),
                                            fontSize: 11.8,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.calendar_today_outlined,
                                        size: 12,
                                        color: mutedColor,
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          'A’zo bo‘lgan sana: $memberDate',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: mutedColor,
                                            fontSize: 11.2,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ] else ...<Widget>[
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.calendar_today_outlined,
                                        size: 12,
                                        color: mutedColor,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'A’zo bo‘lgan sana:',
                                        style: TextStyle(
                                          color: mutedColor,
                                          fontSize: 11.2,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    memberDate,
                                    style: TextStyle(
                                      color: titleColor,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Shared Full-Width Edit Profile Button
        SizedBox(
          width: double.infinity,
          height: 46,
          child: OutlinedButton.icon(
            onPressed: onEditTap,
            icon: const Icon(
              Icons.edit_outlined,
              color: Color(0xFF1677D2),
              size: 17,
            ),
            label: const Text(
              'Ma’lumotni tahrirlash',
              style: TextStyle(
                color: Color(0xFF102B50),
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              side: const BorderSide(color: Color(0xFFD6E5F7), width: 1.1),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ProfileVerificationBadge extends StatelessWidget {
  const _ProfileVerificationBadge({
    required this.isVerified,
    required this.onDarkSurface,
  });

  final bool isVerified;
  final bool onDarkSurface;

  @override
  Widget build(BuildContext context) {
    final bg = onDarkSurface
        ? Colors.white
        : (isVerified ? const Color(0xFFE8F8F0) : const Color(0xFFF1F5F9));
    final fg = isVerified ? const Color(0xFF0F766E) : const Color(0xFF64748B);
    final iconColor = isVerified
        ? const Color(0xFF10B981)
        : const Color(0xFF94A3B8);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isVerified ? Icons.check_circle_rounded : Icons.schedule_rounded,
            size: 14,
            color: iconColor,
          ),
          const SizedBox(width: 5),
          Text(
            isVerified ? 'Tasdiqlangan' : 'Tekshiruvda',
            style: TextStyle(
              color: onDarkSurface ? const Color(0xFF102B50) : fg,
              fontSize: 11.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileReadinessAndStatsCard extends StatelessWidget {
  const _ProfileReadinessAndStatsCard({
    required this.profile,
    required this.isAdvocate,
    required this.stat1Count,
    required this.stat2Count,
    required this.stat3Count,
    required this.onEditTap,
  });

  final UserProfileData profile;
  final bool isAdvocate;
  final int stat1Count;
  final int stat2Count;
  final int stat3Count;
  final VoidCallback onEditTap;

  @override
  Widget build(BuildContext context) {
    final completion = profile.profileCompletion;
    final pct = (completion * 100).round();
    final barColor = pct < 50
        ? YanColors.destructiveRed
        : pct < 80
        ? const Color(0xFF1677D2)
        : const Color(0xFF10B981);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE3ECF6)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x08102B50),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  isAdvocate ? 'Profil to‘liqligi' : 'Yuridik profil to‘liqligi',
                  style: const TextStyle(
                    color: Color(0xFF102B50),
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '${profile.completionPercent} · ${pct >= 80 ? "Mukammal" : "To‘ldiring"}',
                style: TextStyle(
                  color: barColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: completion.clamp(0.06, 1.0),
              minHeight: 7,
              backgroundColor: const Color(0xFFEAF3FC),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 15),
          Row(
            children: <Widget>[
              Expanded(
                child: _ProfileStatItem(
                  icon: Icons.description_outlined,
                  value: '$stat1Count',
                  label: isAdvocate ? 'Hujjatlar' : 'DOCX hujjatlar',
                  color: const Color(0xFF1677D2),
                ),
              ),
              Container(width: 1, height: 36, color: const Color(0xFFE9F0F8)),
              Expanded(
                child: _ProfileStatItem(
                  icon: isAdvocate
                      ? Icons.groups_outlined
                      : Icons.send_outlined,
                  value: '$stat2Count',
                  label: isAdvocate ? 'Mijozlar' : 'Murojaatlar',
                  color: const Color(0xFF1677D2),
                ),
              ),
              Container(width: 1, height: 36, color: const Color(0xFFE9F0F8)),
              Expanded(
                child: _ProfileStatItem(
                  icon: isAdvocate
                      ? Icons.balance_rounded
                      : Icons.layers_outlined,
                  value: '$stat3Count',
                  label: isAdvocate ? 'Ishlar' : 'Jami faoliyat',
                  color: const Color(0xFF102B50),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileStatItem extends StatelessWidget {
  const _ProfileStatItem({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Icon(icon, size: 17, color: color),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF102B50),
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _AdvocateProfessionalMenuCard extends StatelessWidget {
  const _AdvocateProfessionalMenuCard({
    required this.profile,
    required this.activeClientsCount,
    required this.casesCount,
    required this.onEditTap,
  });

  final UserProfileData profile;
  final int activeClientsCount;
  final int casesCount;
  final VoidCallback onEditTap;

  @override
  Widget build(BuildContext context) {
    final licenseSub = profile.lawyerLicenseNumber.trim().isNotEmpty
        ? 'Litsenziya: ${profile.lawyerLicenseNumber.trim()}${profile.lawyerExperienceYears > 0 ? " • ${profile.lawyerExperienceYears} yil tajriba" : ""}'
        : 'Advokatlik litsenziyasi, sertifikatlar';
    final specSub = profile.lawyerSpecialization.trim().isNotEmpty
        ? profile.lawyerSpecialization.trim()
        : 'Fuqarolik, oila, mehnat huquqi va boshqalar';
    final clientsSub = activeClientsCount > 0
        ? 'Faol mijozlar ($activeClientsCount ta), shartnomalar, xizmatlar'
        : 'Faol mijozlar, shartnomalar, xizmatlar';
    final historySub = casesCount > 0
        ? 'Ishlar, murojaatlar va natijalar ($casesCount ta)'
        : 'Ishlar, murojaatlar va natijalar';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE3ECF6)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x08102B50),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: <Widget>[
          _ProfileInformationTile(
            icon: Icons.verified_user_outlined,
            title: 'Litsenziya va malaka',
            subtitle: licenseSub,
            onTap: onEditTap,
          ),
          const Divider(height: 1, indent: 68, color: Color(0xFFEFF4FA)),
          _ProfileInformationTile(
            icon: Icons.balance_rounded,
            title: 'Mutaxassisliklar',
            subtitle: specSub,
            onTap: onEditTap,
          ),
          const Divider(height: 1, indent: 68, color: Color(0xFFEFF4FA)),
          _ProfileInformationTile(
            icon: Icons.groups_outlined,
            title: 'Mijozlar va shartnomalar',
            subtitle: clientsSub,
            onTap: onEditTap,
          ),
          const Divider(height: 1, indent: 68, color: Color(0xFFEFF4FA)),
          _ProfileInformationTile(
            icon: Icons.history_rounded,
            title: 'Faoliyat tarixi',
            subtitle: historySub,
            onTap: onEditTap,
          ),
          if (profile.lawyerBio.trim().isNotEmpty) ...<Widget>[
            const Divider(height: 1, color: Color(0xFFEFF4FA)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Advokat haqida',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    profile.lawyerBio.trim(),
                    style: const TextStyle(
                      color: Color(0xFF102B50),
                      fontSize: 12.8,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileInformationTile extends StatelessWidget {
  const _ProfileInformationTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF3FC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: const Color(0xFF1677D2)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      color: Color(0xFF102B50),
                      fontSize: 14.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeaderRow extends StatelessWidget {
  const _SectionHeaderRow({
    required this.title,
    required this.badgeText,
    required this.icon,
  });

  final String title;
  final String badgeText;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: YanColors.primaryNavy,
              fontSize: 17.5,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: YanColors.lightBlue,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: YanColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13, color: YanColors.primaryBlue),
              const SizedBox(width: 5),
              Text(
                badgeText,
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CredentialsDetailCard extends StatefulWidget {
  const _CredentialsDetailCard({
    required this.profile,
    required this.onCopy,
    required this.onEditTap,
  });

  final UserProfileData profile;
  final void Function(String label, String value) onCopy;
  final VoidCallback onEditTap;

  @override
  State<_CredentialsDetailCard> createState() => _CredentialsDetailCardState();
}

class _CredentialsDetailCardState extends State<_CredentialsDetailCard> {
  bool _showPassport = false;

  String _maskSensitive(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= 4) return '••••';
    return '${trimmed.substring(0, 2)}${'•' * (trimmed.length - 4)}${trimmed.substring(trimmed.length - 2)}';
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final hasAddress = profile.region.trim().isNotEmpty ||
        profile.district.trim().isNotEmpty ||
        profile.streetAddress.trim().isNotEmpty;
    final addressText = hasAddress ? profile.fullAddress : 'Kiritilmagan';

    final cleanDistrict = profile.district.trim();
    final courtText = cleanDistrict.isNotEmpty
        ? 'Fuqarolik ishlari bo‘yicha $cleanDistrict tumanlararo sudi'
        : 'Kiritilmagan';

    final cleanEmail = profile.email.trim();
    final cleanPhone = profile.phone.trim();
    final contactParts = <String>[
      if (cleanEmail.isNotEmpty && !cleanEmail.startsWith('yan360.')) cleanEmail,
      if (cleanPhone.isNotEmpty) cleanPhone,
    ];
    final contactText =
        contactParts.isNotEmpty ? contactParts.join(' • ') : 'Kiritilmagan';

    final cleanPassport = profile.passportOrPinfl.trim();
    final passportDisplay = cleanPassport.isEmpty
        ? 'Kiritilmagan'
        : (_showPassport ? cleanPassport : _maskSensitive(cleanPassport));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE3ECF6)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x08102B50),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: <Widget>[
          _CredentialTile(
            icon: CupertinoIcons.location_solid,
            iconBg: const Color(0xFFEAF3FC),
            iconColor: const Color(0xFF1677D2),
            label: 'Yashash manzili',
            value: addressText,
            onCopy: hasAddress
                ? () => widget.onCopy('Manzil', addressText)
                : widget.onEditTap,
          ),
          const Divider(height: 18, color: Color(0xFFEFF4FA)),
          _CredentialTile(
            icon: CupertinoIcons.building_2_fill,
            iconBg: const Color(0xFFEAF3FC),
            iconColor: const Color(0xFF1677D2),
            label: 'Biriktirilgan sud hududi',
            value: courtText,
            onCopy: cleanDistrict.isNotEmpty
                ? () => widget.onCopy('Sud hududi', courtText)
                : widget.onEditTap,
          ),
          const Divider(height: 18, color: Color(0xFFEFF4FA)),
          _CredentialTile(
            icon: CupertinoIcons.mail_solid,
            iconBg: const Color(0xFFEAF3FC),
            iconColor: const Color(0xFF1677D2),
            label: 'Aloqa ma’lumotlari',
            value: contactText,
            onCopy: cleanPhone.isNotEmpty
                ? () => widget.onCopy('Telefon', cleanPhone)
                : widget.onEditTap,
          ),
          const Divider(height: 18, color: Color(0xFFEFF4FA)),
          _CredentialTile(
            icon: Icons.cake_rounded,
            iconBg: const Color(0xFFEAF3FC),
            iconColor: const Color(0xFF1677D2),
            label: 'Tug‘ilgan sana',
            value: widget.profile.birthDate.trim().isEmpty
                ? 'Kiritilmagan — qo‘shish uchun bosing'
                : widget.profile.birthDate.trim(),
            onCopy: widget.profile.birthDate.trim().isNotEmpty
                ? () => widget.onCopy(
                      'Tug‘ilgan sana',
                      widget.profile.birthDate.trim(),
                    )
                : widget.onEditTap,
          ),
          const Divider(height: 18, color: Color(0xFFEFF4FA)),
          Row(
            children: <Widget>[
              Expanded(
                child: _CredentialTile(
                  icon: CupertinoIcons.creditcard_fill,
                  iconBg: const Color(0xFFEAF3FC),
                  iconColor: const Color(0xFF102B50),
                  label: 'Pasport seriyasi / JSHSHIR',
                  value: passportDisplay,
                  onCopy: cleanPassport.isNotEmpty
                      ? () => widget.onCopy('Pasport', cleanPassport)
                      : widget.onEditTap,
                ),
              ),
              if (cleanPassport.isNotEmpty) ...<Widget>[
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => setState(() => _showPassport = !_showPassport),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F7FC),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _showPassport
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 17,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: LiquidActionButton(
              label: 'Rekvizitlarni yangilash',
              icon: CupertinoIcons.slider_horizontal_3,
              isPrimary: false,
              onPressed: widget.onEditTap,
            ),
          ),
        ],
      ),
    );
  }
}

class _CredentialTile extends StatelessWidget {
  const _CredentialTile({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor, size: 19),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label,
                style: const TextStyle(
                  color: YanColors.mutedText,
                  fontSize: 11.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 13.6,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: onCopy,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: YanColors.lightBlue,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              CupertinoIcons.doc_on_doc,
              size: 15,
              color: YanColors.primaryBlue,
            ),
          ),
        ),
      ],
    );
  }
}

class _ProfileInputField extends StatelessWidget {
  const _ProfileInputField({
    required this.label,
    required this.controller,
    this.placeholder,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final String? placeholder;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            color: YanColors.mutedText,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        CupertinoTextField(
          controller: controller,
          placeholder: placeholder,
          placeholderStyle: const TextStyle(
            color: YanColors.subtleText,
            fontSize: 13.5,
          ),
          keyboardType: keyboardType,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          style: const TextStyle(
            color: YanColors.primaryNavy,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          decoration: BoxDecoration(
            color: YanColors.lightBlue.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: YanColors.border),
          ),
        ),
      ],
    );
  }
}


class _DeleteAccountPasswordDialog extends StatefulWidget {
  const _DeleteAccountPasswordDialog();

  @override
  State<_DeleteAccountPasswordDialog> createState() =>
      _DeleteAccountPasswordDialogState();
}

class _DeleteAccountPasswordDialogState
    extends State<_DeleteAccountPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();

  // Step 0 = Parolni tasdiqlang, Step 1 = SMS kodni kiriting
  int _step = 0;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  bool _isResendingSms = false;
  int _resendCooldown = 0;
  Timer? _cooldownTimer;
  String? _errorText;
  String _verifiedPassword = '';
  String _freshAccessToken = '';
  String _normalizedPhone = '';

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _passwordController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  String _normalizeUzPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 9) return '998$digits';
    if (digits.length == 12 && digits.startsWith('998')) return digits;
    return digits;
  }

  String _resolveCurrentUserPhone() {
    final user = Supabase.instance.client.auth.currentUser;
    final candidates = <String>[
      userProfile.value.phone,
      (user?.userMetadata?['phone']?.toString() ?? ''),
      (user?.phone ?? ''),
    ];
    for (final c in candidates) {
      final norm = _normalizeUzPhone(c);
      if (RegExp(r'^998\d{9}$').hasMatch(norm)) return norm;
    }
    final email = (user?.email ?? '').trim();
    final match = RegExp(r'998\d{9}').firstMatch(email);
    if (match != null) return match.group(0)!;
    return '';
  }

  String _formatMaskedPhone(String normPhone) {
    if (normPhone.length != 12) return '+$normPhone';
    final code = normPhone.substring(3, 5);
    final last2 = normPhone.substring(10, 12);
    return '+998 $code *** ** $last2';
  }

  void _startCooldown([int seconds = 60]) {
    _cooldownTimer?.cancel();
    setState(() => _resendCooldown = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        timer.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown -= 1);
      }
    });
  }

  Map<String, dynamic>? _tryDecodeJsonMap(dynamic raw) {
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

  String _friendlyError({
    int? status,
    String? code,
    String? serverMessage,
  }) {
    switch (code) {
      case 'invalid_password':
        return 'Kiritilgan parol noto‘g‘ri. Iltimos, parolni tekshirib qaytadan urinib ko‘ring.';
      case 'invalid_otp':
      case 'wrong_code':
        return serverMessage ?? 'SMS tasdiqlash kodi noto‘g‘ri. Qaytadan tekshiring.';
      case 'invalid_otp_format':
        return '6 xonali SMS tasdiqlash kodini to‘liq kiriting.';
      case 'otp_expired':
        return 'SMS kodining amal qilish muddati tugagan. Yangi kod so‘rang.';
      case 'otp_not_found':
        return 'SMS tasdiqlash kodi topilmadi. Yangi kod yuboring.';
      case 'otp_locked':
        return 'Noto‘g‘ri urinishlar soni oshib ketdi. Yangi SMS kod so‘rang.';
      case 'cooldown':
      case 'rate_limited':
        return serverMessage ??
            'Juda ko‘p urinish amalga oshirildi. Biroz kutib qaytadan urinib ko‘ring.';
      case 'invalid_session':
      case 'missing_token':
        return 'Sessiya muddati tugagan. Iltimos, hisobdan chiqib qaytadan kiring.';
    }
    if (status == 401 && (serverMessage == null || serverMessage.isEmpty)) {
      return 'Sessiya muddati tugagan. Iltimos, hisobdan chiqib qaytadan kiring.';
    }
    if (status == 404) {
      return 'Hisobni o‘chirish server funksiyasi hali ulanmagan (404).';
    }
    if (status == 429) {
      return serverMessage ??
          'Juda ko‘p urinish amalga oshirildi. Bir necha daqiqadan so‘ng qaytadan urinib ko‘ring.';
    }
    if (serverMessage != null && serverMessage.trim().isNotEmpty) {
      return serverMessage.trim();
    }
    return 'Hisobni o‘chirishda vaqtinchalik xatolik yuz berdi. Iltimos, birozdan so‘ng qaytadan urinib ko‘ring.';
  }

  Future<bool> _sendDeleteSmsOtp(String phone) async {
    final client = Supabase.instance.client;
    try {
      final response = await client.functions.invoke(
        'sms-otp',
        body: <String, dynamic>{
          'action': 'send',
          'phone': phone,
          'purpose': 'delete_account',
        },
      );
      final data = _tryDecodeJsonMap(response.data);
      if (response.status == 200 && data?['sent'] == true) {
        final cooldown = (data?['cooldown_seconds'] as num?)?.toInt() ?? 60;
        _startCooldown(cooldown);
        return true;
      }
      if (mounted) {
        setState(() {
          _errorText = _friendlyError(
            status: response.status,
            code: data?['code']?.toString(),
            serverMessage: data?['error']?.toString(),
          );
        });
      }
      return false;
    } on FunctionException catch (e) {
      debugPrint('Delete SMS OTP FunctionException (${e.status}): ${e.details}');
      final details = _tryDecodeJsonMap(e.details);
      final retryAfter = (details?['retry_after_seconds'] as num?)?.toInt();
      if (retryAfter != null && retryAfter > 0 && mounted) {
        _startCooldown(retryAfter);
      }
      if (mounted) {
        setState(() {
          _errorText = _friendlyError(
            status: e.status,
            code: details?['code']?.toString(),
            serverMessage: details?['error']?.toString(),
          );
        });
      }
      return false;
    } catch (e) {
      debugPrint('Delete SMS OTP network error: $e');
      if (mounted) {
        setState(() {
          _errorText =
              'SMS yuborishda internet aloqasi uzildi. Aloqani tekshirib qaytadan urinib ko‘ring.';
        });
      }
      return false;
    }
  }

  /// Step 1: Verify current password, then automatically send SMS OTP
  Future<void> _verifyPasswordAndSendSms() async {
    final password = _passwordController.text;
    if (password.trim().length < 6) {
      setState(() {
        _errorText = 'Hisob parolini kiriting (kamida 6 ta belgi).';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    final client = Supabase.instance.client;
    final currentEmail = (client.auth.currentUser?.email ?? '').trim();
    if (currentEmail.isEmpty) {
      setState(() {
        _isSubmitting = false;
        _errorText = 'Sessiya topilmadi. Qaytadan tizimga kiring.';
      });
      return;
    }

    // 1a. Verify password directly with Supabase Auth & obtain fresh Bearer JWT
    String accessToken = client.auth.currentSession?.accessToken ?? '';
    try {
      final authRes = await client.auth.signInWithPassword(
        email: currentEmail,
        password: password,
      );
      accessToken = authRes.session?.accessToken ?? accessToken;
    } on AuthException catch (e) {
      debugPrint('Account deletion password check failed: ${e.message}');
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText =
            'Kiritilgan parol noto‘g‘ri. Iltimos, parolni tekshirib qaytadan urinib ko‘ring.';
      });
      return;
    } catch (e) {
      debugPrint('Account deletion auth network error: $e');
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText =
            'Internet aloqasi uzilgan. Aloqani tekshirib, qaytadan urinib ko‘ring.';
      });
      return;
    }

    // 1b. Resolve user's phone & send SMS OTP
    final phone = _resolveCurrentUserPhone();
    if (phone.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText =
            'Hisobga biriktirilgan telefon raqami topilmadi. Profil sozlamalarini tekshiring.';
      });
      return;
    }

    final sent = await _sendDeleteSmsOtp(phone);
    if (!mounted) return;
    if (sent) {
      setState(() {
        _verifiedPassword = password;
        _freshAccessToken = accessToken;
        _normalizedPhone = phone;
        _step = 1;
        _isSubmitting = false;
        _errorText = null;
      });
    } else {
      setState(() => _isSubmitting = false);
    }
  }

  Future<void> _resendSmsCode() async {
    if (_isResendingSms || _resendCooldown > 0 || _normalizedPhone.isEmpty) {
      return;
    }
    setState(() {
      _isResendingSms = true;
      _errorText = null;
    });
    await _sendDeleteSmsOtp(_normalizedPhone);
    if (mounted) {
      setState(() => _isResendingSms = false);
    }
  }

  /// Step 2: Verify SMS OTP + Password on server & permanently delete account
  Future<void> _confirmOtpAndDelete() async {
    final otpCode = _otpController.text.replaceAll(RegExp(r'\D'), '');
    if (otpCode.length != 6) {
      setState(() {
        _errorText = 'SMS orqali kelgan 6 xonali kodni to‘liq kiriting.';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    final client = Supabase.instance.client;
    final token = _freshAccessToken.isNotEmpty
        ? _freshAccessToken
        : (client.auth.currentSession?.accessToken ?? '');

    try {
      final response = await client.functions.invoke(
        'delete-my-account',
        headers: token.isNotEmpty
            ? <String, String>{'Authorization': 'Bearer $token'}
            : null,
        body: <String, dynamic>{
          'password': _verifiedPassword,
          'otp_code': otpCode,
          'phone': _normalizedPhone,
        },
      );

      final data = _tryDecodeJsonMap(response.data);
      if (response.status == 200 && data?['deleted'] == true) {
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      debugPrint(
        'Account deletion unexpected response (${response.status}): ${response.data}',
      );
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = _friendlyError(
          status: response.status,
          code: data?['code']?.toString(),
          serverMessage: data?['error']?.toString(),
        );
      });
    } on FunctionException catch (e) {
      debugPrint(
        'Account deletion FunctionException (${e.status}): ${e.details}',
      );
      final detailsMap = _tryDecodeJsonMap(e.details);
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = _friendlyError(
          status: e.status,
          code: detailsMap?['code']?.toString(),
          serverMessage: detailsMap?['error']?.toString(),
        );
      });
    } catch (e) {
      debugPrint('Account deletion network error: $e');
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText =
            'Internet aloqasi uzilgan. Aloqani tekshirib, qaytadan urinib ko‘ring.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOtpStep = _step == 1;

    return Dialog(
      backgroundColor: YanColors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Step indicator + title
            Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    isOtpStep
                        ? CupertinoIcons.chat_bubble_text_fill
                        : CupertinoIcons.lock_shield_fill,
                    color: const Color(0xFFDC2626),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        isOtpStep ? 'SMS kodni tasdiqlang' : 'Parolni tasdiqlang',
                        style: const TextStyle(
                          color: YanColors.primaryNavy,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isOtpStep ? '2-qadam / 2 • Yakuniy tasdiqlash' : '1-qadam / 2 • Hisob paroli',
                        style: const TextStyle(
                          color: YanColors.mutedText,
                          fontSize: 11.8,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (!isOtpStep) ...<Widget>[
              const Text(
                'Hisobingizni butunlay o‘chirish uchun avval amaldagi parolingizni kiriting. So‘ng telefon raqamingizga SMS tasdiqlash kodi yuboriladi:',
                style: TextStyle(
                  color: YanColors.mutedText,
                  fontSize: 13.0,
                  height: 1.42,
                ),
              ),
              const SizedBox(height: 14),
              CupertinoTextField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                enabled: !_isSubmitting,
                autofocus: true,
                placeholder: 'Hisob paroli',
                placeholderStyle: const TextStyle(
                  color: YanColors.subtleText,
                  fontSize: 14,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 12,
                ),
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                decoration: BoxDecoration(
                  color: YanColors.lightBlue.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: _errorText != null
                        ? const Color(0xFFDC2626)
                        : YanColors.border,
                  ),
                ),
                suffix: GestureDetector(
                  onTap: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Icon(
                      _obscurePassword
                          ? CupertinoIcons.eye
                          : CupertinoIcons.eye_slash,
                      size: 19,
                      color: YanColors.mutedText,
                    ),
                  ),
                ),
                onSubmitted: (_) {
                  if (!_isSubmitting) _verifyPasswordAndSendSms();
                },
              ),
            ] else ...<Widget>[
              Text(
                '${_formatMaskedPhone(_normalizedPhone)} raqamiga yuborilgan 6 xonali SMS tasdiqlash kodini kiriting. Tasdiqlangach hisobingiz avtomatik o‘chiriladi:',
                style: const TextStyle(
                  color: YanColors.mutedText,
                  fontSize: 13.0,
                  height: 1.42,
                ),
              ),
              const SizedBox(height: 14),
              CupertinoTextField(
                controller: _otpController,
                enabled: !_isSubmitting,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textAlign: TextAlign.center,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                placeholder: '• • • • • •',
                placeholderStyle: const TextStyle(
                  color: YanColors.subtleText,
                  fontSize: 18,
                  letterSpacing: 6,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 13,
                ),
                style: const TextStyle(
                  color: YanColors.primaryNavy,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                ),
                decoration: BoxDecoration(
                  color: YanColors.lightBlue.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: _errorText != null
                        ? const Color(0xFFDC2626)
                        : YanColors.border,
                  ),
                ),
                onSubmitted: (_) {
                  if (!_isSubmitting) _confirmOtpAndDelete();
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  onTap: (_resendCooldown > 0 || _isResendingSms || _isSubmitting)
                      ? null
                      : _resendSmsCode,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      _isResendingSms
                          ? 'SMS yuborilmoqda...'
                          : _resendCooldown > 0
                          ? 'Kodni qayta yuborish (${_resendCooldown}s)'
                          : 'Kodni qayta yuborish',
                      style: TextStyle(
                        color: (_resendCooldown > 0 || _isResendingSms)
                            ? YanColors.mutedText
                            : YanColors.primaryBlue,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],

            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFDC2626).withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  _errorText!,
                  style: const TextStyle(
                    color: Color(0xFFB91C1C),
                    fontSize: 12.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: YanColors.primaryNavy,
                      side: const BorderSide(color: YanColors.border),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Bekor qilish',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isSubmitting
                        ? null
                        : (isOtpStep
                              ? _confirmOtpAndDelete
                              : _verifyPasswordAndSendSms),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isOtpStep
                          ? const Color(0xFFDC2626)
                          : YanColors.primaryBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            isOtpStep ? 'O‘chirish' : 'SMS yuborish',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final TextEditingController _currentPwdCtrl = TextEditingController();
  final TextEditingController _otpCtrl = TextEditingController();
  final TextEditingController _newPwdCtrl = TextEditingController();
  final TextEditingController _confirmPwdCtrl = TextEditingController();

  bool _step2SmsAndNewPwd = false;
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _busy = false;
  String? _error;
  String _resolvedPhone = '';
  int _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _currentPwdCtrl.dispose();
    _otpCtrl.dispose();
    _newPwdCtrl.dispose();
    _confirmPwdCtrl.dispose();
    super.dispose();
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        t.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds -= 1);
      }
    });
  }

  String _resolveUserPhone() {
    final p1 = userProfile.value.phone.trim();
    if (p1.replaceAll(RegExp(r'\D'), '').length >= 9) return p1;
    final metaPhone =
        Supabase.instance.client.auth.currentUser?.userMetadata?['phone']
            ?.toString()
            .trim() ??
        '';
    if (metaPhone.replaceAll(RegExp(r'\D'), '').length >= 9) return metaPhone;
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    final m = RegExp(r'998\d{9}').firstMatch(email);
    if (m != null) return '+${m.group(0)}';
    return '';
  }

  String _normalizePhoneForSms(String raw) {
    var d = raw.replaceAll(RegExp(r'\D'), '');
    if (d.length == 9) d = '998$d';
    return '+$d';
  }

  String _extractErrorMessage(dynamic data, String fallback) {
    if (data is Map) {
      final e = (data['error'] ?? data['message'] ?? '').toString().trim();
      if (e.isNotEmpty) return e;
    } else if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          final e =
              (decoded['error'] ?? decoded['message'] ?? '').toString().trim();
          if (e.isNotEmpty) return e;
        }
      } catch (_) {}
    }
    return fallback;
  }

  Future<void> _sendChangePasswordSms() async {
    final phone = _normalizePhoneForSms(_resolvedPhone);
    final res = await Supabase.instance.client.functions.invoke(
      'sms-otp',
      body: <String, dynamic>{
        'action': 'send',
        'phone': phone,
        'purpose': 'change_password',
      },
    );
    if (res.status >= 400) {
      throw Exception(
        _extractErrorMessage(
          res.data,
          'SMS kod yuborishda xatolik yuz berdi. Qaytadan urinib ko‘ring.',
        ),
      );
    }
    _startResendCooldown();
  }

  Future<void> _verifyCurrentPasswordAndSendSms() async {
    final currentPwd = _currentPwdCtrl.text;
    if (currentPwd.length < 6) {
      setState(() => _error = 'Joriy parolni to‘liq kiriting (kamida 6 belgi).');
      return;
    }

    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    final phone = _resolveUserPhone();
    if (email.isEmpty || phone.isEmpty) {
      setState(
        () => _error =
            'Telefon raqami topilmadi. Iltimos, qayta tizimga kiring.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _resolvedPhone = phone;
    });

    try {
      // Step 1a: Verify current password against Supabase GoTrue
      await Supabase.instance.client.auth.signInWithPassword(
        email: email,
        password: currentPwd,
      );

      // Step 1b: Current password is valid -> automatically send SMS OTP
      await _sendChangePasswordSms();

      if (!mounted) return;
      setState(() {
        _step2SmsAndNewPwd = true;
        _busy = false;
      });
    } on AuthException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Joriy parol noto‘g‘ri. Iltimos, tekshirib qaytadan kiriting.';
      });
    } on FunctionException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _extractErrorMessage(
          e.details,
          'SMS kod yuborishda xatolik yuz berdi.',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _verifySmsAndUpdatePassword() async {
    final code = _otpCtrl.text.replaceAll(RegExp(r'\D'), '');
    final newPwd = _newPwdCtrl.text;
    final confirmPwd = _confirmPwdCtrl.text;

    if (code.length != 6) {
      setState(() => _error = '6 xonali SMS tasdiqlash kodini kiriting.');
      return;
    }
    if (newPwd.length < 6) {
      setState(
        () => _error = 'Yangi parol kamida 6 ta belgidan iborat bo‘lishi kerak.',
      );
      return;
    }
    if (newPwd != confirmPwd) {
      setState(() => _error = 'Yangi parollar bir-biriga mos kelmadi.');
      return;
    }
    if (newPwd == _currentPwdCtrl.text) {
      setState(
        () => _error = 'Yangi parol joriy paroldan farq qilishi kerak.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final phone = _normalizePhoneForSms(_resolvedPhone);
      final verifyRes = await Supabase.instance.client.functions.invoke(
        'sms-otp',
        body: <String, dynamic>{
          'action': 'verify',
          'phone': phone,
          'code': code,
          'purpose': 'change_password',
        },
      );
      if (verifyRes.status >= 400) {
        throw Exception(
          _extractErrorMessage(
            verifyRes.data,
            'SMS tasdiqlash kodi noto‘g‘ri yoki muddati tugagan.',
          ),
        );
      }

      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: newPwd),
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FunctionException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _extractErrorMessage(
          e.details,
          'SMS tasdiqlash kodi noto‘g‘ri.',
        );
      });
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Parolni yangilashda xatolik: ${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        _step2SmsAndNewPwd
            ? '2/2 SMS kod va yangi parol'
            : '1/2 Parolni o‘zgartirish',
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: YanColors.primaryNavy,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (!_step2SmsAndNewPwd) ...<Widget>[
              const Text(
                'Davom etish uchun avval joriy hisob parolingizni kiriting. To‘g‘ri tasdiqlangach telefoningizga SMS kod yuboriladi.',
                style: TextStyle(fontSize: 13, color: YanColors.mutedText),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _currentPwdCtrl,
                obscureText: _obscureCurrent,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: 'Joriy parol',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureCurrent
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 19,
                    ),
                    onPressed: () =>
                        setState(() => _obscureCurrent = !_obscureCurrent),
                  ),
                ),
              ),
            ] else ...<Widget>[
              Text(
                '$_resolvedPhone raqamiga 6 xonali SMS kod yuborildi. Kodni va yangi parolni kiriting.',
                style: const TextStyle(fontSize: 13, color: YanColors.mutedText),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _otpCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: '6 xonali SMS kod',
                  counterText: '',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: (_busy || _resendSeconds > 0)
                      ? null
                      : () async {
                          setState(() {
                            _busy = true;
                            _error = null;
                          });
                          try {
                            await _sendChangePasswordSms();
                          } catch (e) {
                            _error = e.toString().replaceFirst('Exception: ', '');
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                  child: Text(
                    _resendSeconds > 0
                        ? 'Qayta yuborish ($_resendSeconds s)'
                        : 'Kodni qayta yuborish',
                    style: const TextStyle(fontSize: 12.2),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _newPwdCtrl,
                obscureText: _obscureNew,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: 'Yangi parol (kamida 6 belgi)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureNew
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 19,
                    ),
                    onPressed: () => setState(() => _obscureNew = !_obscureNew),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _confirmPwdCtrl,
                obscureText: _obscureConfirm,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: 'Yangi parolni tasdiqlang',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureConfirm
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 19,
                    ),
                    onPressed: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                ),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFDC2626),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Bekor qilish'),
        ),
        ElevatedButton(
          onPressed: _busy
              ? null
              : (_step2SmsAndNewPwd
                  ? _verifySmsAndUpdatePassword
                  : _verifyCurrentPasswordAndSendSms),
          style: ElevatedButton.styleFrom(
            backgroundColor: YanColors.primaryBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(_step2SmsAndNewPwd ? 'Saqlash' : 'Davom etish'),
        ),
      ],
    );
  }
}