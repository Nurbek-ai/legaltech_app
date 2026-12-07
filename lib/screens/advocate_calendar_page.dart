import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/crm_models.dart';
import '../services/consultation_service.dart';
import '../services/crm_repository.dart';
import '../shared/user_profile.dart';
import 'case_folder/case_folder_page.dart';

/// Advocate Calendar Control Center ("Advokat Kalendari" — Apple-Clean White & Sky-Blue Design):
/// - Manage upcoming 7 days (today + 6 days) across all 24 hours & 3x 19-min slots
/// - Block (remove) full busy days, full hours, or exact 19-min slots in real time
/// - Restore (cancel removal) of any blocked day, hour, or slot with one tap
/// - View all client-booked consultations for each day
class AdvocateCalendarPage extends StatefulWidget {
  const AdvocateCalendarPage({
    super.key,
    required this.profile,
  });

  final UserProfileData profile;

  @override
  State<AdvocateCalendarPage> createState() => _AdvocateCalendarPageState();
}

class _AdvocateCalendarPageState extends State<AdvocateCalendarPage> {
  // Apple-Clean Bright Sky-Blue & Pure White Palette
  static const Color _bgTop = Color(0xFFE7F3FF);
  static const Color _bgMid = Color(0xFFF6FAFF);
  static const Color _bgBottom = Color(0xFFFFFFFF);
  static const Color _cardWhite = Color(0xFFFFFFFF);
  static const Color _softIce = Color(0xFFF0F7FF);
  static const Color _brandBlue = Color(0xFF1677FF);
  static const Color _skyBlue = Color(0xFF3B9EFF);
  static const Color _inkNavy = Color(0xFF0B1F3A);
  static const Color _mutedSlate = Color(0xFF64748B);
  static const Color _borderBlue = Color(0xFFDCEBFF);
  static const Color _emerald = Color(0xFF10B981);
  static const Color _emeraldSoft = Color(0xFFECFDF5);
  static const Color _rose = Color(0xFFE11D48);
  static const Color _roseSoft = Color(0xFFFFF1F2);
  static const Color _amber = Color(0xFFD97706);
  static const Color _amberSoft = Color(0xFFFFFBEB);

  static const List<String> _uzMonths = <String>[
    'Yanvar', 'Fevral', 'Mart', 'Aprel', 'May', 'Iyun',
    'Iyul', 'Avgust', 'Sentabr', 'Oktabr', 'Noyabr', 'Dekabr',
  ];
  static const List<String> _uzWeekdays = <String>[
    'DU', 'SE', 'CH', 'PA', 'JU', 'SH', 'YA',
  ];

  late DateTime _selectedDate;
  late DateTime _focusedMonth;
  int _selectedHour = DateTime.now().hour;
  bool _isBusyUpdating = false;

  String get _advocateId {
    final authId = Supabase.instance.client.auth.currentUser?.id ?? '';
    return authId.trim().isNotEmpty
        ? authId.trim()
        : widget.profile.clientId.trim();
  }

  DateTime get _todayDate {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  String get _selectedDateKey =>
      ConsultationSlotMath.dateKeyOf(_selectedDate);

  bool get _isSelectedToday =>
      _selectedDate.year == _todayDate.year &&
      _selectedDate.month == _todayDate.month &&
      _selectedDate.day == _todayDate.day;

  bool get _isWithinClientBookingWindow {
    final diff = _selectedDate.difference(_todayDate).inDays;
    return diff >= 0 && diff <= 6;
  }

  void _selectDate(DateTime dt) {
    final clean = DateTime(dt.year, dt.month, dt.day);
    HapticFeedback.selectionClick();
    setState(() {
      _selectedDate = clean;
      _focusedMonth = DateTime(clean.year, clean.month, 1);
    });
  }

  void _changeMonth(int delta) {
    HapticFeedback.selectionClick();
    setState(() {
      _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + delta, 1);
    });
  }

  Future<void> _pickAnyDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2035, 12, 31),
    );
    if (picked != null) {
      _selectDate(picked);
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedDate = _todayDate;
    _focusedMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);
    ConsultationRepository.instance.ensureInitialized();
    ConsultationRepository.instance.refreshAll();
    CrmRepository.instance.fetchAllHearings();
    CrmRepository.instance.fetchContracts();
  }

  Future<void> _toggleDayBlock(bool currentlyBlocked) async {
    if (_isBusyUpdating) return;
    HapticFeedback.mediumImpact();
    setState(() => _isBusyUpdating = true);
    try {
      final err = currentlyBlocked
          ? await ConsultationRepository.instance.unblockTime(
              advocateId: _advocateId,
              blockType: 'day',
              dateKey: _selectedDateKey,
            )
          : await ConsultationRepository.instance.blockTime(
              advocateId: _advocateId,
              blockType: 'day',
              dateKey: _selectedDateKey,
            );
      if (err != null) {
        _showToast(err, isError: true);
      } else {
        _showToast(
          currentlyBlocked
              ? 'Kun qayta ochildi. Mijozlar endi ushbu kunni band qila oladi.'
              : 'Kun yopildi va saqlandi.',
        );
      }
    } finally {
      if (mounted) setState(() => _isBusyUpdating = false);
    }
  }

  Future<void> _toggleHourBlock(int hour, bool currentlyBlocked) async {
    if (_isBusyUpdating) return;
    HapticFeedback.selectionClick();
    setState(() => _isBusyUpdating = true);
    try {
      final err = currentlyBlocked
          ? await ConsultationRepository.instance.unblockTime(
              advocateId: _advocateId,
              blockType: 'hour',
              dateKey: _selectedDateKey,
              hourValue: hour,
            )
          : await ConsultationRepository.instance.blockTime(
              advocateId: _advocateId,
              blockType: 'hour',
              dateKey: _selectedDateKey,
              hourValue: hour,
            );
      if (err != null) {
        _showToast(err, isError: true);
      } else {
        _showToast(
          currentlyBlocked
              ? '${ConsultationSlotMath.formatHour(hour)} soati qayta ochildi.'
              : '${ConsultationSlotMath.formatHour(hour)} soati yopildi va saqlandi.',
        );
      }
    } finally {
      if (mounted) setState(() => _isBusyUpdating = false);
    }
  }

  Future<void> _toggleSlotBlock(
    int hour,
    int slotIdx,
    bool currentlyBlocked,
  ) async {
    if (_isBusyUpdating) return;
    HapticFeedback.selectionClick();
    setState(() => _isBusyUpdating = true);
    try {
      final range = ConsultationSlotMath.formatSlotRange(hour, slotIdx);
      final err = currentlyBlocked
          ? await ConsultationRepository.instance.unblockTime(
              advocateId: _advocateId,
              blockType: 'slot',
              dateKey: _selectedDateKey,
              hourValue: hour,
              slotIndex: slotIdx,
            )
          : await ConsultationRepository.instance.blockTime(
              advocateId: _advocateId,
              blockType: 'slot',
              dateKey: _selectedDateKey,
              hourValue: hour,
              slotIndex: slotIdx,
            );
      if (err != null) {
        _showToast(err, isError: true);
      } else {
        _showToast(
          currentlyBlocked
              ? '$range vaqti qayta ochildi.'
              : '$range vaqti yopildi va saqlandi.',
        );
      }
    } finally {
      if (mounted) setState(() => _isBusyUpdating = false);
    }
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? _rose : _inkNavy,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  BoxDecoration _appleCardDecoration({double radius = 24}) => BoxDecoration(
    color: _cardWhite,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: _borderBlue, width: 1),
    boxShadow: <BoxShadow>[
      BoxShadow(
        color: _brandBlue.withValues(alpha: 0.06),
        blurRadius: 22,
        offset: const Offset(0, 8),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgBottom,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: <double>[0.0, 0.34, 1.0],
            colors: <Color>[_bgTop, _bgMid, _bgBottom],
          ),
        ),
        child: SafeArea(
          child: ValueListenableBuilder<List<AdvocateBlockedSlot>>(
            valueListenable: ConsultationRepository.instance.blockedSlots,
            builder: (context, _, __) {
              return ValueListenableBuilder<List<CrmHearing>>(
                valueListenable: CrmRepository.instance.allUpcomingHearings,
                builder: (context, allHearings, ___) {
                  return ValueListenableBuilder<List<ConsultationBooking>>(
                    valueListenable: ConsultationRepository.instance.consultations,
                    builder: (context, _, __) {
                      final repo = ConsultationRepository.instance;
                  final advId = _advocateId;
                  final dateKey = _selectedDateKey;
                  final isDayBlocked = repo.isDayBlocked(advId, dateKey);
                  final isExplicitHourBlocked = repo.blockedSlots.value.any(
                    (b) =>
                        YanRoleDataCatalog.isSameParticipant(
                          b.advocateId,
                          advId,
                        ) &&
                        b.blockType == 'hour' &&
                        b.dateKey == dateKey &&
                        b.hourValue == _selectedHour,
                  );

                  final myBookings = repo.bookingsForAdvocate(advId);
                  final dayBookings = myBookings
                      .where((b) => b.dateKey == dateKey && b.isActiveStatus)
                      .toList();
                  final myBlockedRules = repo.blockedSlotsForAdvocate(advId);

                  return Column(
                    children: <Widget>[
                      _buildTopBar(
                        myBookings.where((b) => b.isActiveStatus).length,
                      ),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
                          children: <Widget>[
                            _buildFullMonthCalendar(
                              repo,
                              advId,
                              myBookings,
                              allHearings,
                            ),
                            const SizedBox(height: 14),
                            _buildCourtHearingsCard(dateKey, allHearings),
                            const SizedBox(height: 14),

                            // Full-Day Block / Restore Control Card
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: isDayBlocked ? _roseSoft : _cardWhite,
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: isDayBlocked
                                      ? _rose.withValues(alpha: 0.35)
                                      : _borderBlue,
                                ),
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: _brandBlue.withValues(alpha: 0.06),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: isDayBlocked
                                          ? _rose.withValues(alpha: 0.14)
                                          : _emeraldSoft,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(
                                      isDayBlocked
                                          ? Icons.event_busy_rounded
                                          : Icons.event_available_rounded,
                                      color: isDayBlocked ? _rose : _emerald,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          ConsultationSlotMath
                                              .formatFriendlyDate(
                                                _selectedDate,
                                              ),
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w900,
                                            color: _inkNavy,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          isDayBlocked
                                              ? 'Bu kun to‘liq yopilgan (band)'
                                              : _isWithinClientBookingWindow
                                              ? 'Ochiq (7 kunlik mijoz oynasi) • ${dayBookings.length} ta uchrashuv'
                                              : 'Oldindan boshqarish • ${dayBookings.length} ta uchrashuv',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: isDayBlocked
                                                ? _rose
                                                : _mutedSlate,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () => _toggleDayBlock(isDayBlocked),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 13,
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDayBlocked ? _emerald : _rose,
                                        borderRadius: BorderRadius.circular(14),
                                        boxShadow: <BoxShadow>[
                                          BoxShadow(
                                            color:
                                                (isDayBlocked
                                                        ? _emerald
                                                        : _rose)
                                                    .withValues(alpha: 0.25),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: Text(
                                        isDayBlocked
                                            ? 'Kunni ochish'
                                            : 'Kunni yopish',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),

                            // 24-Hour Grid + Selected Hour 3-Slot Controls
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: _appleCardDecoration(radius: 26),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Container(
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: _softIce,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.schedule_rounded,
                                          color: _brandBlue,
                                          size: 16,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Expanded(
                                        child: Text(
                                          'Soat va 19 daqiqalik vaqtlarni boshqarish',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: _inkNavy,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  GridView.builder(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount: 24,
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 4,
                                          mainAxisSpacing: 8,
                                          crossAxisSpacing: 8,
                                          childAspectRatio: 1.72,
                                        ),
                                    itemBuilder: (context, hour) {
                                      final hBlocked = repo.isHourBlocked(
                                        advId,
                                        dateKey,
                                        hour,
                                      );
                                      final hasBookings = dayBookings.any(
                                        (b) => b.hourValue == hour,
                                      );
                                      final hasHearing = allHearings.any(
                                        (h) =>
                                            ConsultationSlotMath.dateKeyOf(
                                                  h.hearingDatetime,
                                                ) ==
                                                dateKey &&
                                            h.hearingDatetime.hour == hour &&
                                            h.status != 'Bekor qilindi',
                                      );
                                      final selected = _selectedHour == hour;

                                      return GestureDetector(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          setState(() => _selectedHour = hour);
                                        },
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 150,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: selected
                                                ? const LinearGradient(
                                                    colors: <Color>[
                                                      _brandBlue,
                                                      _skyBlue,
                                                    ],
                                                  )
                                                : null,
                                            color: selected
                                                ? null
                                                : hBlocked
                                                ? _roseSoft
                                                : hasHearing
                                                ? _amberSoft
                                                : hasBookings
                                                ? _emeraldSoft
                                                : _softIce,
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            border: Border.all(
                                              color: selected
                                                  ? _brandBlue
                                                  : hBlocked
                                                  ? _rose.withValues(
                                                      alpha: 0.35,
                                                    )
                                                  : hasHearing
                                                  ? _amber.withValues(
                                                      alpha: 0.55,
                                                    )
                                                  : hasBookings
                                                  ? _emerald.withValues(
                                                      alpha: 0.5,
                                                    )
                                                  : _borderBlue,
                                              width: selected ? 1.5 : 1,
                                            ),
                                            boxShadow: selected
                                                ? <BoxShadow>[
                                                    BoxShadow(
                                                      color: _brandBlue
                                                          .withValues(
                                                            alpha: 0.25,
                                                          ),
                                                      blurRadius: 10,
                                                      offset: const Offset(
                                                        0,
                                                        4,
                                                      ),
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: <Widget>[
                                              Text(
                                                ConsultationSlotMath.formatHour(
                                                  hour,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 13.2,
                                                  fontWeight: FontWeight.w800,
                                                  color: selected
                                                      ? Colors.white
                                                      : hBlocked
                                                      ? _rose
                                                      : _inkNavy,
                                                ),
                                              ),
                                              Text(
                                                hBlocked
                                                    ? 'Yopiq'
                                                    : hasBookings
                                                    ? 'Mijoz bor'
                                                    : 'Ochiq',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: selected
                                                      ? Colors.white.withValues(
                                                          alpha: 0.9,
                                                        )
                                                      : hBlocked
                                                      ? _rose
                                                      : hasBookings
                                                      ? _emerald
                                                      : _mutedSlate,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 16),
                                  const Divider(height: 1, color: _borderBlue),
                                  const SizedBox(height: 14),

                                  // Selected Hour Action Header
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          '${ConsultationSlotMath.formatHour(_selectedHour)} soati (3 ta qism)',
                                          style: const TextStyle(
                                            fontSize: 14.2,
                                            fontWeight: FontWeight.w900,
                                            color: _inkNavy,
                                          ),
                                        ),
                                      ),
                                      if (!isDayBlocked)
                                        GestureDetector(
                                          onTap: () => _toggleHourBlock(
                                            _selectedHour,
                                            isExplicitHourBlocked,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 11,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isExplicitHourBlocked
                                                  ? _emeraldSoft
                                                  : _roseSoft,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: isExplicitHourBlocked
                                                    ? _emerald.withValues(
                                                        alpha: 0.45,
                                                      )
                                                    : _rose.withValues(
                                                        alpha: 0.4,
                                                      ),
                                              ),
                                            ),
                                            child: Text(
                                              isExplicitHourBlocked
                                                  ? 'Soatni qayta ochish'
                                                  : 'Butun soatni yopish',
                                              style: TextStyle(
                                                fontSize: 11.2,
                                                fontWeight: FontWeight.w800,
                                                color: isExplicitHourBlocked
                                                    ? _emerald
                                                    : _rose,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),

                                  // 3 Individual 19-Minute Slot Tiles
                                  Row(
                                    children: List<Widget>.generate(3, (slotIdx) {
                                      final range =
                                          ConsultationSlotMath.formatSlotRange(
                                            _selectedHour,
                                            slotIdx,
                                          );
                                      final booked = repo.findBookingForSlot(
                                        advId,
                                        dateKey,
                                        _selectedHour,
                                        slotIdx,
                                      );
                                      final explicitSlotBlocked = repo
                                          .blockedSlots
                                          .value
                                          .any(
                                            (b) =>
                                                YanRoleDataCatalog
                                                    .isSameParticipant(
                                                      b.advocateId,
                                                      advId,
                                                    ) &&
                                                b.blockType == 'slot' &&
                                                b.dateKey == dateKey &&
                                                b.hourValue == _selectedHour &&
                                                b.slotIndex == slotIdx,
                                          );
                                      final effectivelyBlocked =
                                          isDayBlocked ||
                                          isExplicitHourBlocked ||
                                          explicitSlotBlocked;

                                      return Expanded(
                                        child: GestureDetector(
                                          onTap:
                                              (booked != null ||
                                                  isDayBlocked ||
                                                  isExplicitHourBlocked)
                                              ? null
                                              : () => _toggleSlotBlock(
                                                  _selectedHour,
                                                  slotIdx,
                                                  explicitSlotBlocked,
                                                ),
                                          child: Container(
                                            margin: EdgeInsets.only(
                                              right: slotIdx < 2 ? 8 : 0,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                              horizontal: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: booked != null
                                                  ? _softIce
                                                  : effectivelyBlocked
                                                  ? _roseSoft
                                                  : _emeraldSoft,
                                              borderRadius:
                                                  BorderRadius.circular(15),
                                              border: Border.all(
                                                color: booked != null
                                                    ? _brandBlue
                                                    : effectivelyBlocked
                                                    ? _rose.withValues(
                                                        alpha: 0.4,
                                                      )
                                                    : _emerald.withValues(
                                                        alpha: 0.45,
                                                      ),
                                              ),
                                            ),
                                            child: Column(
                                              children: <Widget>[
                                                Text(
                                                  range,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w900,
                                                    color: booked != null
                                                        ? _brandBlue
                                                        : effectivelyBlocked
                                                        ? _rose
                                                        : _inkNavy,
                                                  ),
                                                ),
                                                const SizedBox(height: 5),
                                                Text(
                                                  booked != null
                                                      ? booked.clientName
                                                      : effectivelyBlocked
                                                      ? (explicitSlotBlocked
                                                            ? 'Yopiq (Ochish)'
                                                            : 'Yopilgan')
                                                      : 'Ochiq (Yopish)',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: booked != null
                                                        ? _brandBlue
                                                        : effectivelyBlocked
                                                        ? _rose
                                                        : _emerald,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Blocked Times List with One-Tap Cancel/Restore
                            if (myBlockedRules.isNotEmpty) ...<Widget>[
                              const Padding(
                                padding: EdgeInsets.only(left: 4, bottom: 8),
                                child: Text(
                                  'YOPILGAN VAQTLAR (BEKOR QILISH / QAYTA OCHISH)',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                    color: _brandBlue,
                                  ),
                                ),
                              ),
                              ...myBlockedRules.map((rule) {
                                final dLabel =
                                    ConsultationSlotMath.formatFriendlyDate(
                                      ConsultationSlotMath.parseDateKey(
                                        rule.dateKey,
                                      ),
                                    );
                                final scopeLabel = rule.blockType == 'day'
                                    ? 'Butun kun yopilgan'
                                    : rule.blockType == 'hour'
                                    ? '${ConsultationSlotMath.formatHour(rule.hourValue ?? 0)} soati yopilgan'
                                    : '${ConsultationSlotMath.formatSlotRange(rule.hourValue ?? 0, rule.slotIndex ?? 0)} yopilgan';

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _cardWhite,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: _rose.withValues(alpha: 0.25),
                                    ),
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                        color: _brandBlue.withValues(
                                          alpha: 0.04,
                                        ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(
                                          color: _roseSoft,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.block_rounded,
                                          size: 18,
                                          color: _rose,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                              dLabel,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w800,
                                                color: _inkNavy,
                                              ),
                                            ),
                                            Text(
                                              scopeLabel,
                                              style: const TextStyle(
                                                fontSize: 11.8,
                                                color: _mutedSlate,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: () async {
                                          HapticFeedback.selectionClick();
                                          await repo.unblockByEntry(rule);
                                          _showToast('Vaqt qayta ochildi.');
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 7,
                                          ),
                                          decoration: BoxDecoration(
                                            color: _emeraldSoft,
                                            borderRadius: BorderRadius.circular(
                                              11,
                                            ),
                                            border: Border.all(
                                              color: _emerald.withValues(
                                                alpha: 0.5,
                                              ),
                                            ),
                                          ),
                                          child: const Text(
                                            'Qayta ochish',
                                            style: TextStyle(
                                              fontSize: 11.2,
                                              fontWeight: FontWeight.w800,
                                              color: _emerald,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(int activeBookingsCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: <Widget>[
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: _cardWhite,
                shape: BoxShape.circle,
                border: Border.all(color: _borderBlue),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: _brandBlue.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: _inkNavy,
                size: 18,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Advokat Kalendari',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: _inkNavy,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  'Band kun va soatlarni boshqarish • $activeBookingsCount ta faol uchrashuv',
                  style: const TextStyle(
                    fontSize: 11.8,
                    color: _brandBlue,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => ConsultationRepository.instance.refreshAll(),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _cardWhite,
                shape: BoxShape.circle,
                border: Border.all(color: _borderBlue),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: _brandBlue.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: _isBusyUpdating
                  ? const CupertinoActivityIndicator(color: _brandBlue)
                  : const Icon(
                      CupertinoIcons.refresh,
                      color: _brandBlue,
                      size: 18,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFullMonthCalendar(
    ConsultationRepository repo,
    String advId,
    List<ConsultationBooking> myBookings,
    List<CrmHearing> allHearings,
  ) {
    final year = _focusedMonth.year;
    final month = _focusedMonth.month;
    final firstOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leadingEmpty = firstOfMonth.weekday - 1; // Monday = 1 -> 0 leading
    final totalCells = ((leadingEmpty + daysInMonth + 6) ~/ 7) * 7;

    // Pre-index events by dateKey for fast O(1) cell rendering
    final hearingCountByDay = <String, int>{};
    for (final h in allHearings) {
      if (h.status == 'Bekor qilindi') continue;
      final k = ConsultationSlotMath.dateKeyOf(h.hearingDatetime);
      hearingCountByDay[k] = (hearingCountByDay[k] ?? 0) + 1;
    }
    final bookingCountByDay = <String, int>{};
    for (final b in myBookings) {
      if (!b.isActiveStatus) continue;
      bookingCountByDay[b.dateKey] = (bookingCountByDay[b.dateKey] ?? 0) + 1;
    }

    final monthLabel = '${_uzMonths[month - 1]} $year';
    final isCurrentMonth =
        year == _todayDate.year && month == _todayDate.month;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: _appleCardDecoration(radius: 26),
      child: Column(
        children: <Widget>[
          // Month Navigation Header
          Row(
            children: <Widget>[
              _calendarIconBtn(
                icon: CupertinoIcons.chevron_left,
                onTap: () => _changeMonth(-1),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GestureDetector(
                  onTap: _pickAnyDate,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        monthLabel,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: _inkNavy,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        CupertinoIcons.chevron_down,
                        size: 14,
                        color: _brandBlue,
                      ),
                    ],
                  ),
                ),
              ),
              if (!_isSelectedToday || !isCurrentMonth) ...<Widget>[
                GestureDetector(
                  onTap: () => _selectDate(_todayDate),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _softIce,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _borderBlue),
                    ),
                    child: const Text(
                      'Bugun',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _brandBlue,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              _calendarIconBtn(
                icon: CupertinoIcons.chevron_right,
                onTap: () => _changeMonth(1),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Weekday Headers (DU..YA)
          Row(
            children: _uzWeekdays.asMap().entries.map((entry) {
              final isWeekend = entry.key >= 5;
              return Expanded(
                child: Center(
                  child: Text(
                    entry.value,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: isWeekend
                          ? _rose.withValues(alpha: 0.75)
                          : _mutedSlate,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),

          // Month Days Grid
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 6,
              crossAxisSpacing: 4,
              childAspectRatio: 0.92,
            ),
            itemBuilder: (context, index) {
              final dayNum = index - leadingEmpty + 1;
              if (dayNum < 1 || dayNum > daysInMonth) {
                return const SizedBox.shrink();
              }

              final d = DateTime(year, month, dayNum);
              final dKey = ConsultationSlotMath.dateKeyOf(d);
              final isSelected = d.year == _selectedDate.year &&
                  d.month == _selectedDate.month &&
                  d.day == _selectedDate.day;
              final isToday = d.year == _todayDate.year &&
                  d.month == _todayDate.month &&
                  d.day == _todayDate.day;
              final isPast = d.isBefore(_todayDate);
              final isBlocked = repo.isDayBlocked(advId, dKey);
              final hearings = hearingCountByDay[dKey] ?? 0;
              final bookings = bookingCountByDay[dKey] ?? 0;

              return GestureDetector(
                onTap: () => _selectDate(d),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  decoration: BoxDecoration(
                    gradient: isSelected
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[_brandBlue, _skyBlue],
                          )
                        : null,
                    color: isSelected
                        ? null
                        : isBlocked
                        ? _roseSoft
                        : isToday
                        ? _softIce
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: isSelected
                          ? _brandBlue
                          : isToday
                          ? _brandBlue.withValues(alpha: 0.65)
                          : isBlocked
                          ? _rose.withValues(alpha: 0.35)
                          : hearings > 0
                          ? _amber.withValues(alpha: 0.45)
                          : Colors.transparent,
                      width: isSelected || isToday ? 1.4 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        '$dayNum',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: isSelected || isToday || hearings > 0
                              ? FontWeight.w900
                              : FontWeight.w700,
                          color: isSelected
                              ? Colors.white
                              : isBlocked
                              ? _rose
                              : isPast
                              ? _mutedSlate.withValues(alpha: 0.55)
                              : _inkNavy,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          if (hearings > 0)
                            _eventDot(
                              isSelected ? Colors.white : _amber,
                            ),
                          if (bookings > 0)
                            _eventDot(
                              isSelected ? Colors.white : _emerald,
                            ),
                          if (isBlocked)
                            _eventDot(
                              isSelected ? Colors.white : _rose,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 10),
          // Clean Legend Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _softIce.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: <Widget>[
                _legendItem(_amber, 'Sud majlisi'),
                _legendItem(_emerald, 'Konsultatsiya'),
                _legendItem(_rose, 'Yopiq kun'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _calendarIconBtn({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: _softIce,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: _borderBlue),
        ),
        child: Icon(icon, size: 16, color: _inkNavy),
      ),
    );
  }

  Widget _eventDot(Color color) {
    return Container(
      width: 5.5,
      height: 5.5,
      margin: const EdgeInsets.symmetric(horizontal: 1.5),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.8,
            fontWeight: FontWeight.w700,
            color: _mutedSlate,
          ),
        ),
      ],
    );
  }

  Widget _buildCourtHearingsCard(
    String selectedDateKey,
    List<CrmHearing> allHearings,
  ) {
    final contractsMap = <String, CrmContract>{
      for (final c in CrmRepository.instance.contracts.value) c.id: c,
    };

    final dayHearings = allHearings
        .where(
          (h) =>
              ConsultationSlotMath.dateKeyOf(h.hearingDatetime) ==
                  selectedDateKey &&
              h.status != 'Bekor qilindi',
        )
        .toList();

    final now = DateTime.now();
    final upcomingOtherDays = allHearings
        .where(
          (h) =>
              h.hearingDatetime.isAfter(now) &&
              ConsultationSlotMath.dateKeyOf(h.hearingDatetime) !=
                  selectedDateKey &&
              h.status == 'Rejalashtirilgan',
        )
        .take(5)
        .toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardWhite,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: dayHearings.isNotEmpty
              ? _amber.withValues(alpha: 0.45)
              : _borderBlue,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: _brandBlue.withValues(alpha: 0.06),
            blurRadius: 18,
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
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _amberSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  CupertinoIcons.hammer_fill,
                  color: _amber,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Sud va tergov majlislari',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: _inkNavy,
                      ),
                    ),
                    Text(
                      dayHearings.isEmpty
                          ? '${ConsultationSlotMath.formatFriendlyDate(_selectedDate)} — majlis yo‘q'
                          : '${dayHearings.length} ta sud / tergov tadbiri',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _mutedSlate,
                      ),
                    ),
                  ],
                ),
              ),
              if (dayHearings.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _amberSoft,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${dayHearings.length} ta',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _amber,
                    ),
                  ),
                ),
            ],
          ),
          if (dayHearings.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            for (final h in dayHearings)
              _buildHearingTile(h, contractsMap[h.contractId]),
          ],
          if (upcomingOtherDays.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            const Text(
              'Boshqa kunlardagi kelgusi majlislar (sanaga o‘tish uchun bosing)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: _mutedSlate,
              ),
            ),
            const SizedBox(height: 6),
            for (final h in upcomingOtherDays)
              _buildHearingTile(
                h,
                contractsMap[h.contractId],
                showDate: true,
                jumpOnDateTap: true,
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildHearingTile(
    CrmHearing h,
    CrmContract? contract, {
    bool showDate = false,
    bool jumpOnDateTap = false,
  }) {
    final dt = h.hearingDatetime;
    final timeStr =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    final dateStr =
        '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}';
    final clientLabel = contract != null && contract.clientName.isNotEmpty
        ? contract.clientName
        : 'Ish jildi';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CaseFolderPage(
                contractId: h.contractId,
                initialTitle: clientLabel,
              ),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: _amberSoft.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _amber.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: <Widget>[
              GestureDetector(
                onTap: jumpOnDateTap ? () => _selectDate(dt) : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _amber,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    showDate ? '$dateStr\n$timeStr' : timeStr,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${h.eventType} • $clientLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _inkNavy,
                      ),
                    ),
                    if (h.locationOrLink.isNotEmpty)
                      Text(
                        h.locationOrLink,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: _mutedSlate,
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: _amber,
              ),
            ],
          ),
        ),
      ),
    );
  }
}