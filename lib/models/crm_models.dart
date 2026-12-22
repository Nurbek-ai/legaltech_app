import '../shared/user_profile.dart';

// ============================================================================
// YAN360 Legal CRM — Models, Dropdown Catalogs & RBAC Permission Helper
// Place at: lib/models/crm_models.dart
// ============================================================================

/// Exact dropdown options matching `Mijoz_Ish_Jildi_Shablon.xlsx` and SQL CHECK constraints.
class CrmCatalogs {
  CrmCatalogs._();

  static const List<String> contractStatuses = <String>[
    'Jarayonda',
    'Sudda',
    'Tergovda',
    'Kutishda',
    'Yakunlangan',
    "To'xtatilgan",
  ];

  static const List<String> currencies = <String>['UZS', 'USD'];

  static const List<String> caseTypes = <String>[
    "Ma'muriy",
    'Fuqarolik',
    'Iqtisodiy',
    'Jinoyat',
    'Tergovga qadar',
    'Konsalting',
  ];

  static const List<String> stageStatuses = <String>[
    '1-instansiya',
    'Apellyatsiya',
    'Kassatsiya',
    'Taftish',
    'Ijro ishi',
    'Yakunlangan',
  ];

  static const List<String> hearingEventTypes = <String>[
    'Dastlabki eshituv',
    'Asosiy sud majlisi',
    "So'roq",
    'Yuzlashtirish',
    'Ekspertiza',
    'Sayyor sud',
    'Boshqa',
  ];

  static const List<String> hearingStatuses = <String>[
    'Rejalashtirilgan',
    "Bo'lib o'tdi",
    'Qoldirildi',
    'Bekor qilindi',
  ];

  static const List<String> deliveryMethods = <String>[
    'E-xat',
    'E-sud',
    'My.gov.uz',
    'murojaat.gov.uz',
    'Pochta (buyurtma)',
    "Qo'lda topshirildi",
    'Telegram/Email',
  ];

  static const List<String> preparedResultStatuses = <String>[
    'Kutilmoqda',
    'Javob keldi',
    'Qanoatlantirildi',
    'Rad etildi',
    "Muddati o'tdi",
  ];

  static const List<String> copyTypes = <String>[
    'Asl nusxa',
    'Notarial nusxa',
    'Oddiy nusxa',
    'Elektron (PDF)',
  ];

  static const List<String> incomingStatuses = <String>[
    'Yangi',
    'Ijroda',
    'Bajarildi',
    'Shikoyat kiritildi',
    "Ma'lumot uchun",
  ];

  static const List<String> partyStatuses = <String>[
    'Ishonch bildiruvchi',
    'Javobgar',
    "Da'vogar",
    'Uchinchi shaxs',
    'Guvoh',
    'Ekspert',
    'Boshqa',
  ];

  static const List<String> incomePaymentMethods = <String>[
    "Pul o'tkazish (Bank)",
    'Naqd pul',
    'Plastik karta (P2P)',
    'Click / Payme',
  ];

  static const List<String> expensePaymentMethods = <String>[
    "Pul o'tkazish (Bank)",
    'Naqd pul',
    'Plastik karta',
    'E-sud / Billing',
  ];

  static const List<String> expenseCategories = <String>[
    'Davlat boji',
    'Pochta',
    'Ekspertiza',
    'Transport',
    'Notarial xarajat',
    'Boshqa',
  ];

  static const List<String> caseStatuses = <String>[
    'Jarayonda',
    'Yakunlangan',
  ];

  static const List<String> actionCourts = <String>[
    'FIB Yuqori Chirchiq tumanlararo sudi',
    "FIB Mirzo Ulug'bek tumanlararo sudi",
    'Toshkent viloyat sudi',
    'Toshkent shahar sudi',
    'Toshkent tumanlararo iqtisodiy sudi',
    "Toshkent tumanlararo ma'muriy sudi",
    "O'zR Oliy sudi",
  ];

  static const List<String> actionDocTypes = <String>[
    "Da'vo arizasi",
    'Iltimosnoma',
    'Apellyatsiya shikoyati',
    'Kassatsiya shikoyati',
    'Taftish shikoyati',
    'Rayosat arizasi',
    "Yangi ochilgan holat bo'yicha ariza",
    "E'tiroz (Otziv)",
    'Boshqa',
  ];

  static const List<String> incomingDocTitles = <String>[
    'Qaror',
    'Ajrim',
    'Hal qiluv qarori',
    'Hukm',
    'Xususiy ajrim',
    'Ijro varaqasi',
    "Chaqiruv qog'ozi",
    'Rasmiy xat',
    'Shikoyat',
    'Ariza',
  ];

  static const List<String> additionalContractTypes = <String>[
    "Qo'shimcha shartnoma",
    'Yangi shartnoma',
    "Qo'shimcha kelishuv",
    'Order',
  ];

  static const List<String> additionalContractStatuses = <String>[
    'Amalda',
    'Yakunlangan',
    'Bekor qilingan',
  ];

  static const List<String> actionResults = <String>[
    '',
    'Ijobiy',
    'Rad qilingan',
    "Ko'rib chiqilmoqda",
  ];
}

/// Role-based UI permission flags derived strictly from the DOCX RBAC matrix
/// (+ client Module 5 document upload & own Module 6 details).
class CrmPermissions {
  const CrmPermissions({
    required this.isStaff,
    required this.isAdvocateOrAdmin,
    required this.isAssistant,
    required this.isClient,
    required this.canEditContract,
    required this.canDeleteContract,
    required this.canCreateOrEditCase,
    required this.canDeleteCase,
    required this.canViewInternalCaseFields,
    required this.canManageHearings,
    required this.canUploadStaffDocs,
    required this.canDeleteStaffDocs,
    required this.canUploadClientOpis,
    required this.canManageAllParties,
    required this.canEditOwnParty,
    required this.canViewFinance,
    required this.canManageFinance,
    required this.canViewFirmExpenses,
  });

  final bool isStaff;
  final bool isAdvocateOrAdmin;
  final bool isAssistant;
  final bool isClient;

  final bool canEditContract;
  final bool canDeleteContract;
  final bool canCreateOrEditCase;
  final bool canDeleteCase;
  final bool canViewInternalCaseFields;
  final bool canManageHearings;
  final bool canUploadStaffDocs;
  final bool canDeleteStaffDocs;
  final bool canUploadClientOpis;
  final bool canManageAllParties;
  final bool canEditOwnParty;
  final bool canViewFinance;
  final bool canManageFinance;
  final bool canViewFirmExpenses;

  factory CrmPermissions.forRole(UserRole role) {
    switch (role) {
      case UserRole.advokat:
        return const CrmPermissions(
          isStaff: true,
          isAdvocateOrAdmin: true,
          isAssistant: false,
          isClient: false,
          canEditContract: true,
          canDeleteContract: true,
          canCreateOrEditCase: true,
          canDeleteCase: true,
          canViewInternalCaseFields: true,
          canManageHearings: true,
          canUploadStaffDocs: true,
          canDeleteStaffDocs: true,
          canUploadClientOpis: true,
          canManageAllParties: true,
          canEditOwnParty: true,
          canViewFinance: true,
          canManageFinance: true,
          canViewFirmExpenses: true,
        );
      case UserRole.yordamchi:
        return const CrmPermissions(
          isStaff: true,
          isAdvocateOrAdmin: false,
          isAssistant: true,
          isClient: false,
          canEditContract: false,
          canDeleteContract: false,
          canCreateOrEditCase: true,
          canDeleteCase: false,
          canViewInternalCaseFields: true,
          canManageHearings: true,
          canUploadStaffDocs: true,
          canDeleteStaffDocs: false,
          canUploadClientOpis: true,
          canManageAllParties: true,
          canEditOwnParty: false,
          canViewFinance: false, // Kotib has NO access to Modules 8 & 9
          canManageFinance: false,
          canViewFirmExpenses: false,
        );
      case UserRole.mijoz:
      case UserRole.oddiy:
        return const CrmPermissions(
          isStaff: false,
          isAdvocateOrAdmin: false,
          isAssistant: false,
          isClient: true,
          canEditContract: false,
          canDeleteContract: false,
          canCreateOrEditCase: false,
          canDeleteCase: false,
          canViewInternalCaseFields: false,
          canManageHearings: false,
          canUploadStaffDocs: false,
          canDeleteStaffDocs: false,
          canUploadClientOpis: true, // Client can provide essential docs in Module 5
          canManageAllParties: false,
          canEditOwnParty: true, // Client can edit own Rekvizitlar in Module 6
          canViewFinance: true, // Own income + Mijoz hisobidan expenses
          canManageFinance: false,
          canViewFirmExpenses: false,
        );
    }
  }
}

DateTime? _parseDate(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  return DateTime.tryParse(s)?.toLocal();
}

String? _formatSqlDate(DateTime? dt) {
  if (dt == null) return null;
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

double _parseDouble(dynamic raw) {
  if (raw == null) return 0;
  if (raw is num) return raw.toDouble();
  return double.tryParse(raw.toString()) ?? 0;
}

// ----------------------------------------------------------------------------
// MODULE 1: Umumiy ma'lumot (`crm_contracts_summary` / `crm_contracts`)
// ----------------------------------------------------------------------------
class CrmContract {
  const CrmContract({
    required this.id,
    this.caseCode = '',
    this.linkId,
    this.clientId,
    this.advocateId,
    this.assistantId,
    this.clientName = '',
    this.contractNumber = '',
    this.contractDate,
    this.orderNumber = '',
    this.orderDate,
    this.orderFileName = '',
    this.orderFilePath = '',
    this.disputeSummary = '',
    this.startDate,
    this.deadlineDate,
    this.status = 'Jarayonda',
    this.contractAmount = 0,
    this.currency = 'UZS',
    this.totalPaid = 0,
    this.remainingDebt = 0,
    this.linkedCaseNumbers = '',
    this.casesCount = 0,
    this.createdAt,
  });

  final String id;
  final String caseCode;
  final String? linkId;
  final String? clientId;
  final String? advocateId;
  final String? assistantId;
  final String clientName;
  final String contractNumber;
  final DateTime? contractDate;
  final String orderNumber;
  final DateTime? orderDate;
  final String orderFileName;
  final String orderFilePath;
  final String disputeSummary;
  final DateTime? startDate;
  final DateTime? deadlineDate;
  final String status;
  final double contractAmount;
  final String currency;
  final double totalPaid;
  final double remainingDebt;
  final String linkedCaseNumbers;
  final int casesCount;
  final DateTime? createdAt;

  double get paymentProgress {
    if (contractAmount <= 0) return 0;
    return (totalPaid / contractAmount).clamp(0.0, 1.0);
  }

  factory CrmContract.fromJson(Map<String, dynamic> map) {
    final amount = _parseDouble(map['contract_amount']);
    final paid = _parseDouble(map['total_paid']);
    final debt = map.containsKey('remaining_debt')
        ? _parseDouble(map['remaining_debt'])
        : (amount - paid);
    return CrmContract(
      id: (map['id']?.toString() ?? '').trim(),
      caseCode: (map['case_code']?.toString() ?? '').trim(),
      linkId: map['link_id']?.toString(),
      clientId: map['client_id']?.toString(),
      advocateId: map['advocate_id']?.toString(),
      assistantId: map['assistant_id']?.toString(),
      clientName: (map['client_name']?.toString() ?? '').trim(),
      contractNumber: (map['contract_number']?.toString() ?? '').trim(),
      contractDate: _parseDate(map['contract_date']),
      orderNumber: (map['order_number']?.toString() ?? '').trim(),
      orderDate: _parseDate(map['order_date']),
      orderFileName: (map['order_file_name']?.toString() ?? '').trim(),
      orderFilePath: (map['order_file_path']?.toString() ?? '').trim(),
      disputeSummary: (map['dispute_summary']?.toString() ?? '').trim(),
      startDate: _parseDate(map['start_date']),
      deadlineDate: _parseDate(map['deadline_date']),
      status: (map['status']?.toString() ?? 'Jarayonda').trim(),
      contractAmount: amount,
      currency: (map['currency']?.toString() ?? 'UZS').trim(),
      totalPaid: paid,
      remainingDebt: debt,
      linkedCaseNumbers: (map['linked_case_numbers']?.toString() ?? '').trim(),
      casesCount: (map['cases_count'] as num?)?.toInt() ?? 0,
      createdAt: _parseDate(map['created_at']),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        if (linkId != null && linkId!.isNotEmpty) 'link_id': linkId,
        if (clientId != null && clientId!.isNotEmpty) 'client_id': clientId,
        if (advocateId != null && advocateId!.isNotEmpty)
          'advocate_id': advocateId,
        if (assistantId != null && assistantId!.isNotEmpty)
          'assistant_id': assistantId,
        'client_name': clientName,
        'contract_number': contractNumber,
        'contract_date': _formatSqlDate(contractDate),
        'order_number': orderNumber,
        'order_date': _formatSqlDate(orderDate),
        'order_file_name': orderFileName,
        'order_file_path': orderFilePath,
        'dispute_summary': disputeSummary,
        'start_date': _formatSqlDate(startDate),
        'deadline_date': _formatSqlDate(deadlineDate),
        'status': status,
        'contract_amount': contractAmount,
        'currency': currency,
      };
}

// ----------------------------------------------------------------------------
// MODULE 2: Ish tafsilotlari (`crm_cases` / `crm_cases_client_view`)
// ----------------------------------------------------------------------------
class CrmCase {
  const CrmCase({
    required this.id,
    required this.contractId,
    this.caseIndex = 1,
    this.caseNumber = '',
    this.orderNumber = '',
    this.orderDate,
    this.caseStatus = 'Jarayonda',
    this.courtName = '',
    this.caseType = 'Fuqarolik',
    this.judgeName = '',
    this.courtSecretaryName = '',
    this.courtSecretaryPhone = '',
    this.opponentName = '',
    this.caseSummary = '',
    this.prosecutorName = '',
    this.additionalParties = '',
    this.stageStatus = '1-instansiya',
    this.nextActionInternal = '',
    this.assigneeId,
    this.assigneeName = '',
    this.caseProgressKey = '',
  });

  final String id;
  final String contractId;
  final int caseIndex;
  final String caseNumber;
  final String orderNumber;
  final DateTime? orderDate;
  final String caseStatus;
  final String courtName;
  final String caseType;
  final String judgeName;
  final String courtSecretaryName; // Internal only (empty for clients)
  final String courtSecretaryPhone; // Internal only (empty for clients)
  final String opponentName;
  final String caseSummary;
  final String prosecutorName;
  final String additionalParties;
  final String stageStatus;
  final String nextActionInternal; // Internal only (empty for clients)
  final String? assigneeId;
  final String assigneeName;
  final String caseProgressKey;

  String get displayLabel => '$caseIndex-ish';

  factory CrmCase.fromJson(Map<String, dynamic> map) {
    return CrmCase(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseIndex: (map['case_index'] as num?)?.toInt() ?? 1,
      caseNumber: (map['case_number']?.toString() ?? '').trim(),
      orderNumber: (map['order_number']?.toString() ?? '').trim(),
      orderDate: _parseDate(map['order_date']),
      caseStatus: (map['case_status']?.toString() ?? 'Jarayonda').trim(),
      courtName: (map['court_name']?.toString() ?? '').trim(),
      caseType: (map['case_type']?.toString() ?? 'Fuqarolik').trim(),
      judgeName: (map['judge_name']?.toString() ?? '').trim(),
      courtSecretaryName:
          (map['court_secretary_name']?.toString() ?? '').trim(),
      courtSecretaryPhone:
          (map['court_secretary_phone']?.toString() ?? '').trim(),
      opponentName: (map['opponent_name']?.toString() ?? '').trim(),
      caseSummary: (map['case_summary']?.toString() ?? '').trim(),
      prosecutorName: (map['prosecutor_name']?.toString() ?? '').trim(),
      additionalParties: (map['additional_parties']?.toString() ?? '').trim(),
      stageStatus: (map['stage_status']?.toString() ?? '1-instansiya').trim(),
      nextActionInternal:
          (map['next_action_internal']?.toString() ?? '').trim(),
      assigneeId: map['assignee_id']?.toString(),
      assigneeName: (map['assignee_name']?.toString() ?? '').trim(),
      caseProgressKey: (map['case_progress_key']?.toString() ?? '').trim(),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        'case_index': caseIndex,
        'case_number': caseNumber,
        'order_number': orderNumber,
        'order_date': _formatSqlDate(orderDate),
        'case_status': caseStatus,
        'court_name': courtName,
        'case_type': caseType,
        'judge_name': judgeName,
        'court_secretary_name': courtSecretaryName,
        'court_secretary_phone': courtSecretaryPhone,
        'opponent_name': opponentName,
        'case_summary': caseSummary,
        'prosecutor_name': prosecutorName,
        'additional_parties': additionalParties,
        'stage_status': stageStatus,
        'next_action_internal': nextActionInternal,
        if (assigneeId != null && assigneeId!.isNotEmpty)
          'assignee_id': assigneeId,
        'assignee_name': assigneeName,
        'case_progress_key': caseProgressKey,
      };
}

// ----------------------------------------------------------------------------
// LEVEL 3: Case_Actions (`crm_case_actions` / `crm_case_actions_client_view`)
// ----------------------------------------------------------------------------
class CrmCaseAction {
  const CrmCaseAction({
    required this.id,
    required this.contractId,
    required this.caseId,
    this.actionOrder = 1,
    this.tegishliInstansiya = '',
    this.tayyorlanganHujjat = '',
    this.mazmuni = '',
    this.topshirilganVaqti,
    this.dedline,
    this.natijasi = '',
    this.izoh = '',
    this.sudlovTarkibiSudya = '',
    this.sudKotibi = '',
    this.telRaqami = '',
  });

  final String id;
  final String contractId;
  final String caseId;
  final int actionOrder;
  final String tegishliInstansiya;
  final String tayyorlanganHujjat;
  final String mazmuni;
  final DateTime? topshirilganVaqti;
  final DateTime? dedline;
  final String natijasi; // '' | 'Ijobiy' | 'Rad qilingan' | "Ko'rib chiqilmoqda"
  final String izoh;
  final String sudlovTarkibiSudya;
  final String sudKotibi; // Internal only
  final String telRaqami; // Internal only

  bool get isResolved => natijasi == 'Ijobiy' || natijasi == 'Rad qilingan';

  int? get daysRemaining {
    if (dedline == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(dedline!.year, dedline!.month, dedline!.day);
    return d.difference(today).inDays;
  }

  String get deadlineAlertLevel {
    if (dedline == null || isResolved) return 'normal';
    final days = daysRemaining!;
    if (days < 0 || natijasi.isEmpty) return 'red';
    if (days <= 3) return 'yellow';
    return 'normal';
  }

  factory CrmCaseAction.fromJson(Map<String, dynamic> map) {
    return CrmCaseAction(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseId: (map['case_id']?.toString() ?? '').trim(),
      actionOrder: (map['action_order'] as num?)?.toInt() ?? 1,
      tegishliInstansiya: (map['tegishli_instansiya']?.toString() ?? '').trim(),
      tayyorlanganHujjat: (map['tayyorlangan_hujjat']?.toString() ?? '').trim(),
      mazmuni: (map['mazmuni']?.toString() ?? '').trim(),
      topshirilganVaqti: _parseDate(map['topshirilgan_vaqti']),
      dedline: _parseDate(map['dedline']),
      natijasi: (map['natijasi']?.toString() ?? '').trim(),
      izoh: (map['izoh']?.toString() ?? '').trim(),
      sudlovTarkibiSudya:
          (map['sudlov_tarkibi_sudya']?.toString() ?? '').trim(),
      sudKotibi: (map['sud_kotibi']?.toString() ?? '').trim(),
      telRaqami: (map['tel_raqami']?.toString() ?? '').trim(),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        'case_id': caseId,
        'action_order': actionOrder,
        'tegishli_instansiya': tegishliInstansiya,
        'tayyorlangan_hujjat': tayyorlanganHujjat,
        'mazmuni': mazmuni,
        'topshirilgan_vaqti': _formatSqlDate(topshirilganVaqti),
        'dedline': _formatSqlDate(dedline),
        'natijasi': natijasi,
        'izoh': izoh,
        'sudlov_tarkibi_sudya': sudlovTarkibiSudya,
        'sud_kotibi': sudKotibi,
        'tel_raqami': telRaqami,
      };
}

// ----------------------------------------------------------------------------
// MODULE 3: Sud (tergov) kunlari (`crm_hearings`)
// ----------------------------------------------------------------------------
class CrmHearing {
  const CrmHearing({
    required this.id,
    required this.contractId,
    this.caseId,
    required this.hearingDatetime,
    this.hearingEndDatetime,
    this.locationOrLink = '',
    this.eventType = 'Asosiy sud majlisi',
    this.participantId,
    this.participantName = '',
    this.resultSummary = '',
    this.nextHearingDatetime,
    this.status = 'Rejalashtirilgan',
  });

  final String id;
  final String contractId;
  final String? caseId;
  final DateTime hearingDatetime;
  final DateTime? hearingEndDatetime;
  final String locationOrLink;
  final String eventType;
  final String? participantId;
  final String participantName;
  final String resultSummary;
  final DateTime? nextHearingDatetime;
  final String status;

  DateTime get effectiveEndDatetime =>
      hearingEndDatetime != null && hearingEndDatetime!.isAfter(hearingDatetime)
          ? hearingEndDatetime!
          : hearingDatetime.add(const Duration(hours: 2));

  String get timeRangeLabel {
    String fmt(DateTime d) {
      final dd = d.day.toString().padLeft(2, '0');
      final mm = d.month.toString().padLeft(2, '0');
      final hh = d.hour.toString().padLeft(2, '0');
      final min = d.minute.toString().padLeft(2, '0');
      return '$dd.$mm.${d.year} $hh:$min';
    }

    final startStr = fmt(hearingDatetime);
    if (hearingEndDatetime != null &&
        hearingEndDatetime!.isAfter(hearingDatetime)) {
      final end = hearingEndDatetime!;
      final sameDay = end.year == hearingDatetime.year &&
          end.month == hearingDatetime.month &&
          end.day == hearingDatetime.day;
      final endStr = sameDay
          ? '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}'
          : fmt(end);
      return '$startStr – $endStr';
    }
    return '$startStr (2 soat band)';
  }

  factory CrmHearing.fromJson(Map<String, dynamic> map) {
    return CrmHearing(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseId: map['case_id']?.toString(),
      hearingDatetime: _parseDate(map['hearing_datetime']) ?? DateTime.now(),
      hearingEndDatetime: _parseDate(map['hearing_end_datetime']),
      locationOrLink: (map['location_or_link']?.toString() ?? '').trim(),
      eventType: (map['event_type']?.toString() ?? 'Asosiy sud majlisi').trim(),
      participantId: map['participant_id']?.toString(),
      participantName: (map['participant_name']?.toString() ?? '').trim(),
      resultSummary: (map['result_summary']?.toString() ?? '').trim(),
      nextHearingDatetime: _parseDate(map['next_hearing_datetime']),
      status: (map['status']?.toString() ?? 'Rejalashtirilgan').trim(),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        if (caseId != null && caseId!.isNotEmpty) 'case_id': caseId,
        'hearing_datetime': hearingDatetime.toUtc().toIso8601String(),
        'hearing_end_datetime':
            hearingEndDatetime?.toUtc().toIso8601String(),
        'location_or_link': locationOrLink,
        'event_type': eventType,
        if (participantId != null && participantId!.isNotEmpty)
          'participant_id': participantId,
        'participant_name': participantName,
        'result_summary': resultSummary,
        'next_hearing_datetime':
            nextHearingDatetime?.toUtc().toIso8601String(),
        'status': status,
      };
}

// ----------------------------------------------------------------------------
// MODULES 4, 5, 7: Hujjat aylanishi (`crm_documents`)
// ----------------------------------------------------------------------------
enum CrmDocCategory {
  prepared('prepared', 'Tayyorlangan'),
  submitted('submitted', 'Topshirganlarim (Opis)'),
  incoming('incoming', 'Sud / Organ hujjatlari');

  const CrmDocCategory(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static CrmDocCategory fromDb(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'submitted':
        return CrmDocCategory.submitted;
      case 'incoming':
        return CrmDocCategory.incoming;
      default:
        return CrmDocCategory.prepared;
    }
  }
}

enum CrmDeadlineAlertLevel { none, normal, yellow, red, overdue }

class CrmDocument {
  const CrmDocument({
    required this.id,
    required this.contractId,
    this.caseId,
    required this.category,
    this.title = '',
    this.summary = '',
    this.sender = '',
    this.recipient = '',
    this.docNumber = '',
    this.docDate,
    this.receivedDate,
    this.deadlineDate,
    this.deliveryMethod = '',
    this.resultStatus = '',
    this.copyType = '',
    this.importance = '',
    this.returnDate,
    this.submittedByClient = false,
    this.staffConfirmed = true,
    this.requiredAction = '',
    this.assigneeId,
    this.assigneeName = '',
    this.incomingStatus = '',
    this.fileName = '',
    this.filePath = '',
    this.fileMime = '',
    this.fileSize = 0,
    this.uploadedBy,
    this.createdAt,
  });

  final String id;
  final String contractId;
  final String? caseId;
  final CrmDocCategory category;
  final String title;
  final String summary;
  final String sender;
  final String recipient;
  final String docNumber;
  final DateTime? docDate;
  final DateTime? receivedDate;
  final DateTime? deadlineDate;

  // Module 4
  final String deliveryMethod;
  final String resultStatus;

  // Module 5
  final String copyType;
  final String importance;
  final DateTime? returnDate;
  final bool submittedByClient;
  final bool staffConfirmed;

  // Module 7
  final String requiredAction;
  final String? assigneeId;
  final String assigneeName;
  final String incomingStatus;

  // Attachment
  final String fileName;
  final String filePath;
  final String fileMime;
  final int fileSize;
  final String? uploadedBy;
  final DateTime? createdAt;

  bool get hasAttachment => filePath.isNotEmpty;

  /// Computes the TZ procedural deadline alert (Yellow <= 3 days, Red <= 1 day).
  CrmDeadlineAlertLevel get deadlineAlertLevel {
    if (deadlineDate == null) return CrmDeadlineAlertLevel.none;
    final isOpenPrepared = category == CrmDocCategory.prepared &&
        (resultStatus.isEmpty || resultStatus == 'Kutilmoqda');
    final isOpenIncoming = category == CrmDocCategory.incoming &&
        (incomingStatus.isEmpty ||
            incomingStatus == 'Yangi' ||
            incomingStatus == 'Ijroda');
    if (!isOpenPrepared && !isOpenIncoming) return CrmDeadlineAlertLevel.none;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dl = DateTime(
      deadlineDate!.year,
      deadlineDate!.month,
      deadlineDate!.day,
    );
    final daysLeft = dl.difference(today).inDays;
    if (daysLeft < 0) return CrmDeadlineAlertLevel.overdue;
    if (daysLeft <= 1) return CrmDeadlineAlertLevel.red;
    if (daysLeft <= 3) return CrmDeadlineAlertLevel.yellow;
    return CrmDeadlineAlertLevel.normal;
  }

  int? get daysRemaining {
    if (deadlineDate == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dl = DateTime(
      deadlineDate!.year,
      deadlineDate!.month,
      deadlineDate!.day,
    );
    return dl.difference(today).inDays;
  }

  factory CrmDocument.fromJson(Map<String, dynamic> map) {
    return CrmDocument(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseId: map['case_id']?.toString(),
      category: CrmDocCategory.fromDb(map['doc_category']?.toString()),
      title: (map['title']?.toString() ?? '').trim(),
      summary: (map['summary']?.toString() ?? '').trim(),
      sender: (map['sender']?.toString() ?? '').trim(),
      recipient: (map['recipient']?.toString() ?? '').trim(),
      docNumber: (map['doc_number']?.toString() ?? '').trim(),
      docDate: _parseDate(map['doc_date']),
      receivedDate: _parseDate(map['received_date']),
      deadlineDate: _parseDate(map['deadline_date']),
      deliveryMethod: (map['delivery_method']?.toString() ?? '').trim(),
      resultStatus: (map['result_status']?.toString() ?? '').trim(),
      copyType: (map['copy_type']?.toString() ?? '').trim(),
      importance: (map['importance']?.toString() ?? '').trim(),
      returnDate: _parseDate(map['return_date']),
      submittedByClient: map['submitted_by_client'] == true,
      staffConfirmed: map['staff_confirmed'] != false,
      requiredAction: (map['required_action']?.toString() ?? '').trim(),
      assigneeId: map['assignee_id']?.toString(),
      assigneeName: (map['assignee_name']?.toString() ?? '').trim(),
      incomingStatus: (map['incoming_status']?.toString() ?? '').trim(),
      fileName: (map['file_name']?.toString() ?? '').trim(),
      filePath: (map['file_path']?.toString() ?? '').trim(),
      fileMime: (map['file_mime']?.toString() ?? '').trim(),
      fileSize: (map['file_size'] as num?)?.toInt() ?? 0,
      uploadedBy: map['uploaded_by']?.toString(),
      createdAt: _parseDate(map['created_at']),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        if (caseId != null && caseId!.isNotEmpty) 'case_id': caseId,
        'doc_category': category.dbValue,
        'title': title,
        'summary': summary,
        'sender': sender,
        'recipient': recipient,
        'doc_number': docNumber,
        'doc_date': _formatSqlDate(docDate),
        'received_date': _formatSqlDate(receivedDate),
        'deadline_date': _formatSqlDate(deadlineDate),
        'delivery_method': deliveryMethod,
        'result_status': resultStatus,
        'copy_type': copyType,
        'importance': importance,
        'return_date': _formatSqlDate(returnDate),
        'submitted_by_client': submittedByClient,
        'staff_confirmed': staffConfirmed,
        'required_action': requiredAction,
        if (assigneeId != null && assigneeId!.isNotEmpty)
          'assignee_id': assigneeId,
        'assignee_name': assigneeName,
        'incoming_status': incomingStatus,
        'file_name': fileName,
        'file_path': filePath,
        'file_mime': fileMime,
        'file_size': fileSize,
        if (uploadedBy != null && uploadedBy!.isNotEmpty)
          'uploaded_by': uploadedBy,
      };
}

// ----------------------------------------------------------------------------
// MODULE 6: Rekvizitlar (`crm_parties`)
// ----------------------------------------------------------------------------
class CrmParty {
  const CrmParty({
    required this.id,
    required this.contractId,
    this.userId,
    this.subjectName = '',
    this.partyStatus = 'Ishonch bildiruvchi',
    this.passportOrStir = '',
    this.pinfl = '',
    this.address = '',
    this.phone = '',
    this.bankDetails = '',
  });

  final String id;
  final String contractId;
  final String? userId;
  final String subjectName;
  final String partyStatus;
  final String passportOrStir;
  final String pinfl;
  final String address;
  final String phone;
  final String bankDetails;

  factory CrmParty.fromJson(Map<String, dynamic> map) {
    return CrmParty(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      userId: map['user_id']?.toString(),
      subjectName: (map['subject_name']?.toString() ?? '').trim(),
      partyStatus:
          (map['party_status']?.toString() ?? 'Ishonch bildiruvchi').trim(),
      passportOrStir: (map['passport_or_stir']?.toString() ?? '').trim(),
      pinfl: (map['pinfl']?.toString() ?? '').trim(),
      address: (map['address']?.toString() ?? '').trim(),
      phone: (map['phone']?.toString() ?? '').trim(),
      bankDetails: (map['bank_details']?.toString() ?? '').trim(),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        if (userId != null && userId!.isNotEmpty) 'user_id': userId,
        'subject_name': subjectName,
        'party_status': partyStatus,
        'passport_or_stir': passportOrStir,
        'pinfl': pinfl,
        'address': address,
        'phone': phone,
        'bank_details': bankDetails,
      };
}

// ----------------------------------------------------------------------------
// MODULES 8 & 9: Moliya Kirim / Chiqim (`crm_transactions`)
// ----------------------------------------------------------------------------
class CrmTransaction {
  const CrmTransaction({
    required this.id,
    required this.contractId,
    this.caseId,
    required this.txType, // 'income' | 'expense'
    required this.amount,
    this.currency = 'UZS',
    required this.txDate,
    this.paymentMethod = '',
    this.expenseCategory = '',
    this.paidBy = 'client', // 'client' | 'firm'
    this.receiptFileName = '',
    this.receiptFilePath = '',
    this.note = '',
  });

  final String id;
  final String contractId;
  final String? caseId;
  final String txType;
  final double amount;
  final String currency;
  final DateTime txDate;
  final String paymentMethod;
  final String expenseCategory;
  final String paidBy;
  final String receiptFileName;
  final String receiptFilePath;
  final String note;

  bool get isIncome => txType == 'income';
  bool get isExpense => txType == 'expense';
  bool get isPaidByClient => paidBy == 'client';
  bool get hasReceipt => receiptFilePath.isNotEmpty;

  factory CrmTransaction.fromJson(Map<String, dynamic> map) {
    return CrmTransaction(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseId: map['case_id']?.toString(),
      txType: (map['tx_type']?.toString() ?? 'income').trim(),
      amount: _parseDouble(map['amount']),
      currency: (map['currency']?.toString() ?? 'UZS').trim(),
      txDate: _parseDate(map['tx_date']) ?? DateTime.now(),
      paymentMethod: (map['payment_method']?.toString() ?? '').trim(),
      expenseCategory: (map['expense_category']?.toString() ?? '').trim(),
      paidBy: (map['paid_by']?.toString() ?? 'client').trim(),
      receiptFileName: (map['receipt_file_name']?.toString() ?? '').trim(),
      receiptFilePath: (map['receipt_file_path']?.toString() ?? '').trim(),
      note: (map['note']?.toString() ?? '').trim(),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        'case_id': (caseId != null && caseId!.isNotEmpty) ? caseId : null,
        'tx_type': txType,
        'amount': amount,
        'currency': currency,
        'tx_date': _formatSqlDate(txDate),
        'payment_method': paymentMethod,
        'expense_category': expenseCategory,
        'paid_by': paidBy,
        'receipt_file_name': receiptFileName,
        'receipt_file_path': receiptFilePath,
        'note': note,
      };
}

String formatCrmFileSize(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

// ============================================================================
// MODULE 1B: ADDITIONAL CONTRACTS / ADDENDA (public.crm_additional_contracts)
// ============================================================================

class CrmAdditionalContract {
  const CrmAdditionalContract({
    required this.id,
    required this.contractId,
    this.caseId,
    this.agreementType = "Qo'shimcha shartnoma",
    this.contractNumber = '',
    this.contractDate,
    this.deadlineDate,
    this.orderNumber = '',
    this.orderDate,
    this.subject = '',
    this.amount = 0,
    this.currency = 'UZS',
    this.status = 'Amalda',
    this.fileName = '',
    this.filePath = '',
    this.fileSize = 0,
    this.fileMime = '',
    this.createdAt,
  });

  final String id;
  final String contractId;
  final String? caseId;
  final String agreementType;
  final String contractNumber;
  final DateTime? contractDate;
  final DateTime? deadlineDate;
  final String orderNumber;
  final DateTime? orderDate;
  final String subject;
  final double amount;
  final String currency;
  final String status;
  final String fileName;
  final String filePath;
  final int fileSize;
  final String fileMime;
  final DateTime? createdAt;

  bool get hasAttachment => filePath.isNotEmpty;

  factory CrmAdditionalContract.fromJson(Map<String, dynamic> map) {
    return CrmAdditionalContract(
      id: (map['id']?.toString() ?? '').trim(),
      contractId: (map['contract_id']?.toString() ?? '').trim(),
      caseId: map['case_id']?.toString(),
      agreementType:
          (map['agreement_type']?.toString() ?? "Qo'shimcha shartnoma").trim(),
      contractNumber: (map['contract_number']?.toString() ?? '').trim(),
      contractDate: _parseDate(map['contract_date']),
      deadlineDate: _parseDate(map['deadline_date']),
      orderNumber: (map['order_number']?.toString() ?? '').trim(),
      orderDate: _parseDate(map['order_date']),
      subject: (map['subject']?.toString() ?? '').trim(),
      amount: _parseDouble(map['amount']),
      currency: (map['currency']?.toString() ?? 'UZS').trim(),
      status: (map['status']?.toString() ?? 'Amalda').trim(),
      fileName: (map['file_name']?.toString() ?? '').trim(),
      filePath: (map['file_path']?.toString() ?? '').trim(),
      fileSize: (map['file_size'] as num?)?.toInt() ?? 0,
      fileMime: (map['file_mime']?.toString() ?? '').trim(),
      createdAt: _parseDate(map['created_at']),
    );
  }

  Map<String, dynamic> toWriteJson() => <String, dynamic>{
        'contract_id': contractId,
        'case_id': (caseId != null && caseId!.isNotEmpty) ? caseId : null,
        'agreement_type': agreementType,
        'contract_number': contractNumber,
        'contract_date': _formatSqlDate(contractDate),
        'deadline_date': _formatSqlDate(deadlineDate),
        'order_number': orderNumber,
        'order_date': _formatSqlDate(orderDate),
        'subject': subject,
        'amount': amount,
        'currency': currency,
        'status': status,
        'file_name': fileName,
        'file_path': filePath,
        'file_size': fileSize,
        'file_mime': fileMime,
      };
}